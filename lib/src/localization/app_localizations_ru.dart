// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Russian (`ru`).
class AppLocalizationsRu extends AppLocalizations {
  AppLocalizationsRu([String locale = 'ru']) : super(locale);

  @override
  String get appTitle => 'Иловля';

  @override
  String get settings => 'Настройки';

  @override
  String get addNewMedia => 'Добавить новое медиа';

  @override
  String get search => 'Поиск...';

  @override
  String appVersion(String version) {
    return 'Версия: v$version';
  }

  @override
  String get language => 'Язык';

  @override
  String get systemLanguage => 'Системный язык';

  @override
  String get english => 'English';

  @override
  String get russian => 'Русский';

  @override
  String get refreshList => 'Обновить список';

  @override
  String get moreOptions => 'Больше опций';

  @override
  String get showSeen => 'показать просмотренные';

  @override
  String get showHidden => 'показать скрытые';

  @override
  String get sortByCreated => 'сортировать по созданию';

  @override
  String get sortByUpdated => 'сортировать по обновлению';

  @override
  String get showOnlyWithServerFile => 'показать только с серверным файлом';

  @override
  String get showOnlyWithLocalFile => 'показать только с локальным файлом';

  @override
  String get pasteFromClipboard => 'Вставить из буфера';

  @override
  String get enterMediaUrl => 'Введите URL медиа';

  @override
  String get lookupMediaInfo => 'Поиск информации о медиа';

  @override
  String get toViewInfoPressLookup => 'Для просмотра информации нажмите кнопку поиска выше';

  @override
  String get successfullyAdded => 'успешно добавлено';

  @override
  String get addingUrl => 'Добавление URL';

  @override
  String get noRecordingsInUrl => 'В данном URL нет записей';

  @override
  String get mediaInfoAcquiring => 'Получение информации о медиа...';

  @override
  String get systemTheme => 'Системная тема';

  @override
  String get lightTheme => 'Светлая тема';

  @override
  String get darkTheme => 'Тёмная тема';

  @override
  String get autoMarkViewedWhenPlayed => 'Автоматически отмечать запись как просмотренную при полном воспроизведении';

  @override
  String get updateThumbnailProgress => 'Обновлять миниатюру в соответствии с прогрессом просмотра видео';

  @override
  String get localMediaInfo => 'Информация о локальных медиа';

  @override
  String get totalSize => 'общий размер';

  @override
  String get cleanStaleMedia => 'Очистить устаревшие загруженные медиа';

  @override
  String get cleanAllMedia => 'Очистить ВСЕ загруженные медиа';

  @override
  String get cleanAllMetadata => 'Очистить ВСЕ метаданные для записей';

  @override
  String get cleaned => 'очищено';

  @override
  String get recordingsCleaned => 'записей очищено';

  @override
  String get cleaningStaleFiles => 'очистка устаревших локальных медиафайлов...';

  @override
  String get loading => 'загрузка...';

  @override
  String get loadingInfo => 'Загрузка информации...';

  @override
  String get downloadsInfoLoading => 'Информация о загрузках загружается...';

  @override
  String get noFormatsForRecord => 'Нет форматов для записи';

  @override
  String createdAt(String date, String time) {
    return 'Создано: $date ($time назад)';
  }

  @override
  String get noRecordingsCheckFilters => 'Нет записей. Проверьте настройки фильтра.';

  @override
  String get unauthorizedCheckTokenAndServer => 'Не авторизован: проверьте и укажите токен и URL сервера в настройках';

  @override
  String get recordingsLoadFailed => 'Не удалось загрузить записи';

  @override
  String get loadingInProgress => 'Загрузка...';

  @override
  String get addArbitraryMedia => 'Добавить произвольное медиа';

  @override
  String get addFromClipboard => 'Добавить из буфера обмена';

  @override
  String quotaUsageInfo(String quota, String usage, int files, String free, String store) {
    String _temp0 = intl.Intl.pluralLogic(files, locale: localeName, other: '$files файла', many: '$files файлов', few: '$files файла', one: '$files файл');
    return 'квота: $quota использовано: $usage ($_temp0) свободно: $free$store';
  }

  @override
  String get waitingDataFromServer => 'ожидание данных с сервера...';

  @override
  String get withAudioHandler => 'С аудиообработчиком!';

  @override
  String get seenAt => 'просмотрено';

  @override
  String get duration => 'Длительность';

  @override
  String get hours => 'Часы';

  @override
  String get minutes => 'Минуты';

  @override
  String get seconds => 'Секунды';

  @override
  String updatedAt(String date, String time) {
    return 'Обновлено: $date ($time назад)';
  }

  @override
  String get ago => 'назад';

  @override
  String get copyFileLinkToClipboard => 'Скопировать ссылку на файл в буфер обмена';

  @override
  String get copyCurlCommandToClipboard => 'Скопировать команду curl в буфер обмена';

  @override
  String get playWithEmbeddedMpvPlayer => 'Воспроизвести с помощью встроенного mpv плеера';

  @override
  String get playWithEmbeddedMpvPlayerHorizontalFlip => 'Воспроизвести с помощью встроенного mpv плеера с горизонтальным отражением';

  @override
  String get openInDefaultApplication => 'Открыть в приложении по умолчанию';

  @override
  String get deleteFileOnServerAndFreeQuota => 'Удалить файл с сервера и освободить квоту';

  @override
  String get deleteLocalFile => 'Удалить локальный файл';

  @override
  String get shareDownloadUrlIn => 'Поделиться ссылкой для скачивания...';

  @override
  String get downloadLocalFile => 'Загрузить локальный файл';

  @override
  String preparationStarting(String formatId) {
    return 'Подготовка $formatId начинается';
  }

  @override
  String get downloadServerFormat => 'Загрузить этот формат снова на сервер (подготовить для просмотра)';

  @override
  String get openMediaKit => 'Открыть с MediaKit с обработчиком';

  @override
  String get doWithIt => 'Что с этим делать...';

  @override
  String get areYouSure => 'Вы уверены?';

  @override
  String get deleteServerMediaFile => 'Удалить медиафайл на сервере?';

  @override
  String get deleteLocalDownloadedMediaFile => 'Удалить локальный загруженный медиафайл?';

  @override
  String unexpectedDownloadStatus(String status) {
    return 'Неожиданный статус загрузки $status';
  }

  @override
  String get localFileDownloaded => 'Локальный файл загружен. Нажмите для воспроизведения.';

  @override
  String get downloadToLocalStorage => 'Загрузить медиа в локальное хранилище';

  @override
  String get markAsSeen => 'Отметить эту запись как просмотренную';

  @override
  String get markAsUnseen => 'Отметить эту запись как непросмотренную';

  @override
  String get hideRecording => 'Скрыть эту запись (архивировать)';

  @override
  String get showRecording => 'Показать эту запись (разархивировать)';

  @override
  String get scrollUp => 'Прокрутить наверх';

  @override
  String get scrollDown => 'Прокрутить вниз';

  @override
  String get debugCreatedAt => 'создано';

  @override
  String get debugUpdatedAt => 'обновлено';

  @override
  String get debugDuration => 'длительность';

  @override
  String get debugPosition => 'позиция';

  @override
  String get debugBuffered => 'буферизовано';

  @override
  String get debugBuffering => 'буферизация';

  @override
  String get debugVolume => 'громкость';

  @override
  String get debugAudioBitrate => 'битрейт аудио';

  @override
  String get debugAudioDevice => 'аудиоустройство';

  @override
  String get debugSize => 'размер';

  @override
  String get debugVideoParams => 'параметры видео';

  @override
  String get debugAudioParams => 'параметры аудио';

  @override
  String get playingFrom => 'Воспроизводится из';

  @override
  String get sizeLabel => 'Размер';

  @override
  String get copyVideoUrl => 'Копировать URL видео в буфер';

  @override
  String get cleanServerContent => 'Очистить весь загруженный контент на сервере';

  @override
  String get cleanDeviceMedia => 'Очистить все загруженные медиа с устройства';

  @override
  String get refreshRecord => 'Обновить запись (перечитать с сервера)';

  @override
  String get copyFileLink => 'Копировать ссылку на файл в буфер';

  @override
  String get copyCurlCommand => 'Копировать curl команду в буфер';

  @override
  String get playEmbeddedMpv => 'Воспроизвести во встроенном mpv плеере';

  @override
  String get playEmbeddedMpvFlipped => 'Воспроизвести во встроенном mpv плеере с горизонтальным отражением';

  @override
  String get openDefaultApp => 'Открыть в приложении по умолчанию';

  @override
  String get deleteServerFile => 'Удалить файл на сервере и освободить серверную квоту';

  @override
  String get shareDownloadUrl => 'Поделиться ссылкой для загрузки в...';

  @override
  String copiedToClipboard(String text) {
    return '$text скопировано в буфер обмена';
  }

  @override
  String get preparing => 'подготовка...';

  @override
  String get acquiringInfo => 'Получение информации...';

  @override
  String get seekToPosition => 'Перейти к позиции';

  @override
  String get cancel => 'Отмена';

  @override
  String get seek => 'Перейти';

  @override
  String get positionExceedsDuration => 'Позиция превышает длительность видео';

  @override
  String get duration_ => 'длительность';

  @override
  String get position => 'позиция';

  @override
  String get buffered => 'буферизовано';

  @override
  String get buffering => 'буферизация';

  @override
  String get volume => 'громкость';

  @override
  String get audioBitrate => 'аудио битрейт';

  @override
  String get audioDevice => 'аудио устройство';

  @override
  String get size => 'размер';

  @override
  String get videoParams => 'параметры видео';

  @override
  String get audioParams => 'параметры аудио';

  @override
  String blockedAt(String date) {
    return 'Заблокирован $date';
  }

  @override
  String get unauthorized => 'Не авторизован: проверьте и укажите токен и URL сервера в настройках';

  @override
  String get noRecordings => 'Нет записей. Проверьте настройки фильтра.';

  @override
  String get userProfile => 'Профиль пользователя';

  @override
  String get housekeeping => 'Управление файлами';

  @override
  String get downloadWhilePlaying => 'Загружать во время проигрывания';

  @override
  String get downloadWhilePlayingDescription => 'Сохранять файл во время проигрывания. Проигрывание идёт из загружаемого файла, ничего не скачивается дважды.';

  @override
  String get playbackDownloadNotSaved => 'Файл не удаётся сохранить. Проигрывание продолжается без сохранения.';

  @override
  String playbackInterrupted(String position) {
    return 'Проигрывание прервано. Нажмите воспроизведение, чтобы продолжить с $position.';
  }

  @override
  String playbackDownloadNoAnswer(String duration) {
    return 'сервер не отвечает уже $duration';
  }

  @override
  String get yourTokenProvidedByBot => 'Ваш токен, предоставленный ботом';

  @override
  String get serverUrlProvidedByBot => 'URL сервера, предоставленный ботом';

  @override
  String get applicationColorTheme => 'Цветовая тема приложения';

  @override
  String get playerSpeedRate => 'Скорость воспроизведения';

  @override
  String get mediaDirectory => 'Директория медиафайлов';

  @override
  String get deleteAllDownloadedMediaFiles => 'Это удалит ВСЕ загруженные медиафайлы';

  @override
  String deleteAllMetadataMessage(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count записи', many: '$count записей', few: '$count записей', one: '$count записи');
    return 'Это удалит ВСЕ метаданные для $_temp0,\nзагруженные медиафайлы будут сохранены.\nЭти данные можно загрузить с сервера.';
  }

  @override
  String get deleteAllFilesOnServer => 'Удалить все файлы на сервере?';

  @override
  String get deleteAllLocalFilesOnDevice => 'Удалить все локальные файлы с устройства?';

  @override
  String get continueButton => 'Продолжить';

  @override
  String get downloadThisFormatOnServer => 'Загрузить этот формат и лучшее аудио на сервер (подготовить для просмотра)';

  @override
  String get copyUrlFragmentToClipboard => 'Скопировать URL этого фрагмента в буфер обмена';

  @override
  String get bestVideoAudio => 'Лучшее видео и аудио (b)';

  @override
  String get bestAudio => 'Лучшее аудио (ba*)';

  @override
  String get commonAvailableFormats => 'Общие доступные форматы:';

  @override
  String get availableFormats => 'Доступные форматы:';

  @override
  String formatsCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count формата', many: '$count форматов', few: '$count формата', one: '$count формат');
    return '$_temp0';
  }

  @override
  String get downloadExactFormat => 'Скачать именно этот формат (подготовить для просмотра)';

  @override
  String selectedPosition(String position) {
    return 'Выбранная позиция: $position';
  }

  @override
  String get positionExceedsVideoDuration => 'Позиция превышает длительность видео';

  @override
  String get cleanAllDownloadedContentOnServer => 'Очистить все загруженное содержимое на сервере';

  @override
  String get cleanAllDownloadedMediaFromDevice => 'Очистить все загруженные медиа с устройства';

  @override
  String get downloadsInfoIsLoading => 'Информация о загрузках загружается...';

  @override
  String get copyVideoUrlToClipboard => 'Копировать URL видео в буфер обмена';

  @override
  String get downloadThisFormatAgainOnServer => 'Загрузить этот формат снова на сервере (подготовить для просмотра)';

  @override
  String get openWithMediaKitHandler => 'Открыть с помощью MediaKit';

  @override
  String get playWithEmbeddedMpvPlayerWithHorizontalFlip => 'Воспроизвести с помощью встроенного mpv плеера с горизонтальным отражением';

  @override
  String get couldNotOpenFile => 'Не удалось открыть файл';

  @override
  String get openFileLocation => 'Открыть местоположение...';

  @override
  String get couldNotOpenFileLocation => 'Не удалось открыть местоположение файла';

  @override
  String get copyToDownloads => 'Скопировать в Downloads';

  @override
  String copiedToDownloads(String fileName) {
    return 'Скопировано в Downloads: $fileName';
  }

  @override
  String get copyToDownloadsFailed => 'Не удалось скопировать файл';

  @override
  String get shareFile => 'Отправить файл...';

  @override
  String get localFileDownloadedClickToPlay => 'Локальный файл загружен. Нажмите для воспроизведения.';

  @override
  String get downloadMediaToLocalStorage => 'Загрузить медиа в локальное хранилище';

  @override
  String get markRecordingAsSeen => 'Отметить эту запись как просмотренную';

  @override
  String get markRecordingAsUnseen => 'Отметить эту запись как непросмотренную';

  @override
  String quota(String quota) {
    return 'Квота: $quota';
  }

  @override
  String used(String used) {
    return 'Использовано: $used';
  }

  @override
  String free(String free) {
    return 'Свободно: $free';
  }

  @override
  String files(int files) {
    String _temp0 = intl.Intl.pluralLogic(files, locale: localeName, other: '$files файла', many: '$files файлов', few: '$files файла', one: '$files файл');
    return '$_temp0';
  }

  @override
  String local(String local) {
    return 'Локально: $local';
  }

  @override
  String storage(String storage) {
    return 'Хранилище: $storage';
  }

  @override
  String recordings(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count записи', many: '$count записей', few: '$count записи', one: '$count запись');
    return '$_temp0';
  }

  @override
  String filesWithSize(int number, String size) {
    String _temp0 = intl.Intl.pluralLogic(number, locale: localeName, other: '$number файла', many: '$number файлов', few: '$number файла', one: '$number файл');
    return '$_temp0, общий размер: $size';
  }

  @override
  String get cleanStaleDownloadedMedia => 'Очистить старые загруженные медиа';

  @override
  String filesCleanedMessage(int count, String size) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Очищено $count файла, $size',
      many: 'Очищено $count файлов, $size',
      few: 'Очищено $count файла, $size',
      one: 'Очищен $count файл, $size',
    );
    return '$_temp0';
  }

  @override
  String get cleanAllDownloadedMedia => 'Очистить ВСЕ загруженные медиа';

  @override
  String cleanAllMetadataForRecordings(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count записи', many: '$count записей', few: '$count записей', one: '$count записи');
    return 'Очистить ВСЕ метаданные для $_temp0';
  }

  @override
  String dataLocalPath(String path) {
    return 'Локальный путь данных: $path';
  }

  @override
  String downloadedLocalMediaPath(String path) {
    return 'Локальный путь загруженных медиа: $path';
  }

  @override
  String get cleaningStaleMediaLocalFiles => 'очистка старых локальных медиафайлов...';

  @override
  String tapToPlayInEmbeddingPlayer(String filename) {
    return '$filename нажмите для воспроизведения во встроенном плеере';
  }

  @override
  String get noDownloadsForRecording => 'Нет загрузок для записи';

  @override
  String get filesForThisRecording => 'Файлы для этой записи';

  @override
  String get formatHeader => 'формат';

  @override
  String get resolutionHeader => 'разрешение';

  @override
  String get fpsHeader => 'кадр/с';

  @override
  String get sizeHeader => 'размер';

  @override
  String get id => 'ID';

  @override
  String get url => 'URL';

  @override
  String get ext => 'расш.';

  @override
  String get resolution => 'разрешение';

  @override
  String get fps => 'кадр/с';

  @override
  String get format => 'формат';

  @override
  String get preparingEllipsis => 'подготовка...';

  @override
  String successfullyAddedMessage(String title) {
    return '$title успешно добавлено';
  }

  @override
  String addingUrlWithVariable(String url) {
    return 'Добавление URL $url...';
  }

  @override
  String createdAtWithDate(String date, String timeAgo) {
    return 'Создано: $date ($timeAgo)';
  }

  @override
  String updatedAtWithDate(String date, String timeAgo) {
    return 'Обновлено: $date ($timeAgo)';
  }

  @override
  String localDownloadHeader(String status) {
    return 'Локальная загрузка $status:';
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
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: 'Очищено $count записи', many: 'Очищено $count записей', few: 'Очищено $count записи', one: 'Очищена $count запись');
    return '$_temp0';
  }

  @override
  String copiedToClipboardMessage(String text) {
    return '$text скопировано в буфер обмена';
  }

  @override
  String quotaLabel(String quota) {
    return 'Квота: $quota';
  }

  @override
  String usedLabel(String used) {
    return 'Использовано: $used';
  }

  @override
  String freeLabel(String free) {
    return 'Свободно: $free';
  }

  @override
  String filesLabel(int files) {
    String _temp0 = intl.Intl.pluralLogic(files, locale: localeName, other: '$files файла', many: '$files файлов', few: '$files файла', one: '$files файл');
    return '$_temp0';
  }

  @override
  String localLabel(String local) {
    return 'Локально: $local';
  }

  @override
  String storageLabel(String storage) {
    return 'Хранилище: $storage';
  }

  @override
  String recordingsLabel(int recordings) {
    String _temp0 = intl.Intl.pluralLogic(recordings, locale: localeName, other: '$recordings записи', many: '$recordings записей', few: '$recordings записи', one: '$recordings запись');
    return '$_temp0';
  }

  @override
  String filesTotalSizeLabel(int count, String size) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count файла', many: '$count файлов', few: '$count файла', one: '$count файл');
    return '$_temp0, общий размер: $size';
  }

  @override
  String blockedAtLabel(String date) {
    return 'Заблокировано $date';
  }

  @override
  String get speedSlow => 'медленно';

  @override
  String get speedNormal => 'нормально';

  @override
  String get speedMedium => 'средне';

  @override
  String get speedFast => 'быстро';

  @override
  String get speedVeryFast => 'очень быстро';

  @override
  String get speedSuperFast => 'супер быстро';

  @override
  String get taskStatusEnqueued => 'в очереди';

  @override
  String get taskStatusRunning => 'выполняется';

  @override
  String get taskStatusComplete => 'завершена';

  @override
  String get taskStatusNotFound => 'не найдена';

  @override
  String get taskStatusFailed => 'завершилась с ошибкой';

  @override
  String get taskStatusCanceled => 'отменена';

  @override
  String get taskStatusWaitingToRetry => 'ожидает повтора';

  @override
  String get taskStatusPaused => 'приостановлена';

  @override
  String get cachingMedia => 'Кэширование медиа. После загрузки проигрывание будет производиться из закачанного файла.';

  @override
  String nowPlayingFromLocalFile(String filename) {
    return 'Теперь воспроизводится из локального файла: $filename';
  }

  @override
  String localFileNotFound(String filename) {
    return 'Локальный файл не найден: $filename';
  }

  @override
  String failedToSwitchToLocalFile(String error) {
    return 'Не удалось переключиться на локальный файл: $error';
  }

  @override
  String get tvCast => 'Транслировать на ТВ';

  @override
  String get tvNoReadyDownload => 'На сервере ещё нет готового файла';

  @override
  String get tvPairTitle => 'Подключение к телевизору';

  @override
  String get tvPairHint => 'Откройте страницу /tv в браузере телевизора и введите показанный код';

  @override
  String get tvPairCodeLabel => 'Код подключения';

  @override
  String get tvPairScan => 'Сканировать';

  @override
  String get tvPairConnect => 'Подключить';

  @override
  String get tvPairingFailed => 'Код неизвестен или истёк';

  @override
  String get tvScanTitle => 'Сканирование кода';

  @override
  String get tvScanHint => 'Наведите камеру на код на экране телевизора';

  @override
  String get tvStatusPlaying => 'Воспроизводится на телевизоре';

  @override
  String get tvStatusPaused => 'Пауза на телевизоре';

  @override
  String get tvStatusLoading => 'Загрузка на телевизоре';

  @override
  String get tvStatusReady => 'Телевизор готов';

  @override
  String get tvStatusDisconnected => 'Телевизор не на связи';

  @override
  String get tvDisconnect => 'Отключить телевизор';

  @override
  String get tvPlay => 'Воспроизвести';

  @override
  String get tvPause => 'Пауза';

  @override
  String get tvStop => 'Остановить трансляцию';

  @override
  String get tvCommandFailed => 'Телевизор не принял команду';

  @override
  String get tvSessionLost => 'Связь с телевизором потеряна';

  @override
  String get tvErrorUnsupportedMedia => 'Телевизор не может воспроизвести этот формат';

  @override
  String get tvErrorPlayback => 'Ошибка воспроизведения на телевизоре';

  @override
  String get playbackDetails => 'Подробности';

  @override
  String cleanStaleMediaFailed(String error) {
    return 'Не удалось очистить старые медиа: $error';
  }

  @override
  String get keyboardShortcuts => 'Горячие клавиши';

  @override
  String get showShortcutHelp => 'Показать эту справку';

  @override
  String get selectPreviousRecording => 'Выбрать предыдущую запись';

  @override
  String get selectNextRecording => 'Выбрать следующую запись';

  @override
  String get openSelectedRecording => 'Открыть выбранную запись';

  @override
  String get openRecordingInBrowser => 'Открыть запись в браузере';

  @override
  String get submitMediaUrl => 'Добавить медиа по введённой ссылке';

  @override
  String get seekByTenSeconds => 'Перемотать на 10 секунд';

  @override
  String get seekByThirtySeconds => 'Перемотать на 30 секунд';

  @override
  String get seekByMinute => 'Перемотать на 1 минуту';

  @override
  String get seekByFiveMinutes => 'Перемотать на 5 минут';

  @override
  String get changeVolumeByFivePercent => 'Изменить громкость на 5%';

  @override
  String get selectFirstLastRecording => 'Выбрать первую или последнюю запись';

  @override
  String get goBackOrClose => 'Вернуться назад или закрыть экран';

  @override
  String get playOrPause => 'Воспроизвести или приостановить запись';

  @override
  String deleteLocalFileConfirmation(String filename) {
    return 'Удалить локальный файл $filename?';
  }

  @override
  String get confirmWithEnter => 'Enter — подтвердить';

  @override
  String get cancelWithEscape => 'Esc — отменить';

  @override
  String get showDialogShortcutHelp => '? — показать справку по окну';

  @override
  String get filterSeen => 'Просмотренные';

  @override
  String get filterHidden => 'Скрытые';

  @override
  String get filterLocal => 'Локальные';

  @override
  String get filterServer => 'На сервере';

  @override
  String get filterAudio => 'Аудио';

  @override
  String get filterVideo => 'Видео';

  @override
  String get filterExtractor => 'Источник';

  @override
  String get allExtractors => 'Все источники';

  @override
  String get filterUntagged => 'Без тегов';

  @override
  String get clearFilters => 'Сбросить фильтры';

  @override
  String get resetFilters => 'Сбросить фильтры';

  @override
  String get tags => 'Теги';

  @override
  String get addTag => '+ Тег';

  @override
  String get addTagTitle => 'Добавить тег';

  @override
  String get tagNameHint => 'Название тега';

  @override
  String createAndAttachTag(String name) {
    return 'Создать «$name»';
  }

  @override
  String get removeTagTooltip => 'Убрать тег';

  @override
  String get tagAdded => 'Тег добавлен';

  @override
  String get tagRemoved => 'Тег удалён';

  @override
  String tagMutationFailed(String error) {
    return 'Не удалось обновить теги: $error';
  }

  @override
  String get tagErrorEmpty => 'Название тега не может быть пустым';

  @override
  String get tagErrorTooLong => 'Название тега — не более 50 символов';

  @override
  String get tagErrorInvalidChars => 'Допустимы только буквы, цифры, пробелы, дефис и подчёркивание';

  @override
  String get tagErrorDuplicate => 'Тег с таким названием уже существует';

  @override
  String get tagsOfflineNotice => 'Нет сети — редактирование тегов требует подключения к серверу';

  @override
  String get tagsUnsupportedNotice => 'Теги не поддерживаются этой версией сервера';

  @override
  String get noTagsYet => 'Тегов пока нет';

  @override
  String get addTagsHint => 'Добавить тег (или несколько через запятую)';

  @override
  String get addButton => 'Добавить';

  @override
  String get addStarterSet => 'Добавить базовый набор';

  @override
  String get starterSetTitle => 'Базовый набор тегов';

  @override
  String get starterSetDescription => 'Выберите теги для добавления в библиотеку. Существующие теги останутся без изменений.';

  @override
  String get starterTagNews => 'новости';

  @override
  String get starterTagFilms => 'кино';

  @override
  String get starterTagCommentary => 'публицистика';

  @override
  String get starterTagEntertainment => 'развлечения';

  @override
  String get starterTagAudiobooks => 'аудиокниги';

  @override
  String get starterTagMusic => 'музыка';

  @override
  String get renameTag => 'Переименовать тег';

  @override
  String get rename => 'Переименовать';

  @override
  String get deleteTag => 'Удалить тег';

  @override
  String get delete => 'Удалить';

  @override
  String get selectTags => 'Выбрать';

  @override
  String deleteSelectedTags(int count) {
    return 'Удалить выбранные ($count)';
  }

  @override
  String deleteTagConfirmMessage(String name, int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count записи', many: '$count записей', few: '$count записей', one: '$count записи');
    return 'Удалить тег «$name»? Он будет снят с $_temp0.';
  }

  @override
  String deleteTagsBatchConfirmMessage(int tagCount, int linkCount) {
    String _temp0 = intl.Intl.pluralLogic(
      tagCount,
      locale: localeName,
      other: '$tagCount выбранного тега',
      many: '$tagCount выбранных тегов',
      few: '$tagCount выбранных тега',
      one: '$tagCount выбранный тег',
    );
    String _temp1 = intl.Intl.pluralLogic(
      linkCount,
      locale: localeName,
      other: '$linkCount назначения на записи',
      many: '$linkCount назначений на записи',
      few: '$linkCount назначения на записи',
      one: '$linkCount назначение на запись',
    );
    return 'Удалить $_temp0? Будет снято $_temp1.';
  }

  @override
  String tagRecordingsCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count записи', many: '$count записей', few: '$count записи', one: '$count запись', zero: '0 записей');
    return '$_temp0';
  }

  @override
  String get save => 'Сохранить';

  @override
  String get castPickerTitle => 'Транслировать на приёмник';

  @override
  String get castSectionChromecast => 'Chromecast';

  @override
  String get castSectionBrowserTv => 'Браузерный ТВ';

  @override
  String get castBrowserTvLabel => 'Браузерный ТВ';

  @override
  String castBrowserTvLabelWithId(String shortId) {
    return 'Браузерный ТВ ($shortId)';
  }

  @override
  String castActiveDeviceBanner(String device) {
    return 'Подключено к «$device»';
  }

  @override
  String get castHere => 'Смотреть здесь';

  @override
  String get castScanning => 'Поиск устройств Chromecast…';

  @override
  String get castNoChromecastFound => 'Устройства Chromecast в локальной сети не найдены';

  @override
  String get castDiscoveryUnavailable => 'Автопоиск устройств недоступен — добавьте Chromecast по IP-адресу ниже';

  @override
  String get castAddByIp => 'Добавить Chromecast по IP';

  @override
  String get castPairBrowserTv => 'Подключить браузерный ТВ';

  @override
  String get castManualDialogTitle => 'Добавить Chromecast по IP';

  @override
  String get castManualHostLabel => 'IP-адрес или имя хоста';

  @override
  String get castManualHostHint => '192.168.1.50';

  @override
  String get castManualPortLabel => 'Порт';

  @override
  String get castManualNameLabel => 'Название (необязательно)';

  @override
  String get castManualInvalidHost => 'Введите корректный IP-адрес или имя хоста';

  @override
  String get castManualInvalidPort => 'Порт должен быть от 1 до 65535';

  @override
  String get castRemoveManualDevice => 'Удалить сохранённый Chromecast';

  @override
  String castStatusConnecting(String device) {
    return 'Подключение к «$device»…';
  }

  @override
  String castStatusLoading(String device) {
    return 'Загрузка на «$device»…';
  }

  @override
  String castStatusBuffering(String device) {
    return 'Буферизация на «$device»…';
  }

  @override
  String castStatusPlaying(String device) {
    return 'Воспроизведение на «$device»';
  }

  @override
  String castStatusPaused(String device) {
    return 'Пауза на «$device»';
  }

  @override
  String castStatusReady(String device) {
    return 'Готово на «$device»';
  }

  @override
  String get castErrorConnectionFailed => 'Не удалось подключиться к Chromecast';

  @override
  String get castErrorLaunchFailed => 'Не удалось запустить проигрыватель на Chromecast';

  @override
  String get castErrorUnsupportedMedia => 'Chromecast не поддерживает этот формат';

  @override
  String get castErrorPlaybackFailed => 'Ошибка воспроизведения на Chromecast';

  @override
  String get castErrorConnectionLost => 'Соединение с Chromecast потеряно';

  @override
  String get castErrorTakenOver => 'Воспроизведение на Chromecast перехвачено другим приложением или устройством';

  @override
  String get castVolumeMute => 'Выключить звук';

  @override
  String get castVolumeUnmute => 'Включить звук';

  @override
  String get castVolumeSlider => 'Громкость Chromecast';

  @override
  String get tagsOfflineSyncHint => 'Нет сети — изменения тегов синхронизируются при подключении';

  @override
  String deleteAllMetadataUnsentWarning(int count, int unsentCount) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count записи', many: '$count записей', few: '$count записей', one: '$count записи');
    String _temp1 = intl.Intl.pluralLogic(unsentCount, locale: localeName, other: '$unsentCount записи', many: '$unsentCount записей', few: '$unsentCount записей', one: '$unsentCount записи');
    return 'Это удалит ВСЕ метаданные для $_temp0,\nзагруженные медиафайлы будут сохранены.\nВнимание: у $_temp1 есть неотправленные изменения прогресса или тегов. Они сохранятся в локальной очереди и отправятся при появлении связи с сервером.';
  }

  @override
  String rereadPositionButton(String position) {
    return 'Перечитать позицию ($position)';
  }

  @override
  String refusedPositionBannerMessage(String position) {
    return 'На сервере более новая позиция: $position';
  }

  @override
  String get dismiss => 'Скрыть';
}
