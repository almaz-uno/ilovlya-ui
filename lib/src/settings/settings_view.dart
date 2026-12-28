import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:universal_platform/universal_platform.dart';

import '../alert_dialog.dart';
import '../api/api.dart';
import '../api/api_riverpod.dart';
import '../api/directories_riverpod.dart';
import '../api/housekeeper_riverpod.dart';
import '../api/progress_journal_riverpod.dart';
import '../localization/app_localizations.dart';
import '../keyboard_shortcuts.dart';
import '../media/format.dart';
import '../media/intents.dart';
import '../utils/logger_provider.dart';
import 'app_version_provider.dart';
import 'settings_provider.dart';
import 'tags_settings_tab.dart';

class SettingsView extends ConsumerStatefulWidget {
  const SettingsView({
    super.key,
  });

  static String routeName = "/$pathSettings";

  @override
  ConsumerState<SettingsView> createState() => _SettingsViewState();
}

class _SettingsViewState extends ConsumerState<SettingsView> {
  bool _cleaningStaleMedia = false;
  bool _flushingMetadataCleanup = false;

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsProvider);
    if (!settings.hasValue) {
      return const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      );
    }

    final tokenController = TextEditingController(text: settings.requireValue.token);
    final serverUrlController = TextEditingController(text: settings.requireValue.serverUrl);

    // File management is about files on the device, and a browser keeps none:
    // on web the tab would only wait for directories that do not exist there.
    final withHousekeeping = !UniversalPlatform.isWeb;

    return ScreenShortcuts(
      shortcuts: isDesktopKeyboardPlatform
          ? const {
              SingleActivator(LogicalKeyboardKey.escape): BackIntent(),
              SingleActivator(LogicalKeyboardKey.backspace): BackFromSettingsIntent(),
            }
          : const {},
      allowedWhenTextInputFocused: const {BackIntent},
      actions: {
        BackIntent: CallbackAction<BackIntent>(onInvoke: (_) {
          Navigator.of(context).maybePop();
          return null;
        }),
        BackFromSettingsIntent: CallbackAction<BackFromSettingsIntent>(onInvoke: (_) {
          Navigator.of(context).maybePop();
          return null;
        }),
      },
      help: [ShortcutHelpEntry('Esc / Backspace', AppLocalizations.of(context)!.goBackOrClose)],
      child: FocusTraversalGroup(
        child: DefaultTabController(
      length: withHousekeeping ? 4 : 3,
      initialIndex: withHousekeeping ? 2 : 1,
      child: Scaffold(
        appBar: AppBar(
          bottom: TabBar(
            tabs: [
              Tab(icon: const Icon(Icons.person), text: AppLocalizations.of(context)!.userProfile),
              Tab(icon: const Icon(Icons.settings), text: AppLocalizations.of(context)!.settings),
              if (withHousekeeping)
                Tab(icon: const Icon(Icons.cleaning_services), text: AppLocalizations.of(context)!.housekeeping),
              Tab(icon: const Icon(Icons.label), text: AppLocalizations.of(context)!.tags),
            ],
          ),
          title: Text(AppLocalizations.of(context)!.settings),
        ),
        body: TabBarView(
          children: [
            _tab(<Widget>[
                      const SizedBox(height:0),
                      Consumer(
                        builder: (context, ref, child) {
                          final appVersionAsync = ref.watch(appVersionProvider);
                          return appVersionAsync.when(
                            data: (version) => Text(
                              AppLocalizations.of(context)!.appVersion(version),
                              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                            loading: () => const SizedBox.shrink(),
                            error: (_, _) => const SizedBox.shrink(),
                          );
                        },
                      ),
                      TextField(
                        controller: tokenController,
                        decoration: InputDecoration(labelText: AppLocalizations.of(context)!.yourTokenProvidedByBot),
                        textInputAction: TextInputAction.next,
                        onSubmitted: (String value) {
                          ref.read(settingsProvider.notifier).updateToken(value);
                        },
                      ),
                      TextField(
                        controller: serverUrlController,
                        decoration: InputDecoration(labelText: AppLocalizations.of(context)!.serverUrlProvidedByBot),
                        textInputAction: TextInputAction.next,
                        onSubmitted: (String value) {
                          ref.read(settingsProvider.notifier).updateServerUrl(value);
                        },
                      ),
                    ] +
                    tenantInfo(ref)),
            _tab([
              const SizedBox(height: 0),
              ..._commonSettings(),
            ]),
            if (withHousekeeping)
              _tab([
                const SizedBox(height: 0),
                ..._housekeeping(context),
              ]),
            const TagsSettingsTab(),
          ],
            ),
          ),
        ),
      ),
    );
  }

  // A tab scrolls, so that its content fits a small screen and an open keyboard.
  Widget _tab(List<Widget> children) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 8.0,
        children: children,
      ),
    );
  }

  List<Widget> _commonSettings() {
    return [
      DropdownButtonFormField<ThemeMode>(
        decoration: InputDecoration(labelText: AppLocalizations.of(context)!.applicationColorTheme),
        initialValue: ref.watch(settingsProvider.select((s) => s.value?.theme)),
        alignment: AlignmentDirectional.topStart,
        onChanged: (ThemeMode? theme) {
          ref.read(settingsProvider.notifier).updateTheme(theme ?? ThemeMode.system);
        },
        items: [
          DropdownMenuItem(
            value: ThemeMode.system,
            child: Text(AppLocalizations.of(context)!.systemTheme),
          ),
          DropdownMenuItem(
            value: ThemeMode.light,
            child: Text(AppLocalizations.of(context)!.lightTheme),
          ),
          DropdownMenuItem(
            value: ThemeMode.dark,
            child: Text(AppLocalizations.of(context)!.darkTheme),
          )
        ],
      ),
      DropdownButtonFormField<String>(
        decoration: InputDecoration(labelText: AppLocalizations.of(context)!.language),
        initialValue: ref.watch(settingsProvider.select((s) => s.value?.locale)),
        alignment: AlignmentDirectional.topStart,
        onChanged: (String? locale) {
          ref.read(settingsProvider.notifier).updateLocale(locale ?? "");
        },
        items: [
          DropdownMenuItem<String>(
            value: "",
            child: Text(AppLocalizations.of(context)!.systemLanguage),
          ),
          const DropdownMenuItem<String>(
            value: "en",
            child: Text('English'),
          ),
          const DropdownMenuItem<String>(
            value: "ru",
            child: Text('Русский'),
          ),
        ],
      ),
      DropdownButtonFormField<double>(
        decoration: InputDecoration(labelText: AppLocalizations.of(context)!.playerSpeedRate),
        initialValue: ref.watch(settingsProvider.select((s) => s.value?.playerSpeed)),
        onChanged: (value) {
          ref.read(settingsProvider.notifier).updatePlayerSpeed(value ?? 1.0);
        },
        items: [
          for (final e in getSpeedRates(AppLocalizations.of(context)!).entries)
            DropdownMenuItem(value: e.key, child: Text(e.value)),
        ],
      ),
      SwitchListTile(
        title: Text(AppLocalizations.of(context)!.autoMarkViewedWhenPlayed),
        value: ref.watch(settingsProvider.select((s) => s.value?.autoViewed ?? false)),
        onChanged: (bool? autoViewed) {
          ref.read(settingsProvider.notifier).updateAutoViewed(autoViewed);
        },
        controlAffinity: ListTileControlAffinity.leading,
      ),
      SwitchListTile(
        title: Text(AppLocalizations.of(context)!.updateThumbnailProgress),
        value: ref.watch(settingsProvider.select((s) => s.value?.updateThumbnails ?? false)),
        onChanged: (bool? updateThumbnails) {
          ref.read(settingsProvider.notifier).updateUpdateThumbnails(updateThumbnails);
        },
        controlAffinity: ListTileControlAffinity.leading,
      ),
    ];
  }

  List<Widget> tenantInfo(WidgetRef ref) {
    final tenant = ref.watch(getTenantProvider);
    final w = <Widget>[];
    if (tenant.isLoading) w.add(const CircularProgressIndicator());
    if (tenant.hasError) w.add(Text("${tenant.error}"));
    if (tenant.hasValue) {
      final t = tenant.requireValue;
      w.add(Text("${t.firstName} ${t.lastName} (${t.username})"));
      if (t.blockedAt != null) {
        w.add(Text(AppLocalizations.of(context)!.blockedAt("${tenant.requireValue.blockedAt}")));
      }
      w.add(Text(AppLocalizations.of(context)!.quota(t.quotaStr())));
      w.add(Text(AppLocalizations.of(context)!.used(t.usageStr())));
      w.add(Text(AppLocalizations.of(context)!.free(t.freeStr())));
      w.add(Text(AppLocalizations.of(context)!.files(t.files)));
      w.add(Text(AppLocalizations.of(context)!.local(t.localUsageStr())));
      w.add(Text(AppLocalizations.of(context)!.storage(t.storeUsageStr())));
    }
    return w;
  }

  List<Widget> _housekeeping(BuildContext context) {
    final ref = (context as WidgetRef);
    final media = ref.watch(localMediaHousekeeperProvider);
    final data = ref.watch(localDataProvider);
    final sp = ref.watch(storePlacesProvider);

    if (!media.hasValue || !data.hasValue || !sp.hasValue) {
      return [const CircularProgressIndicator()];
    }

    final (number, size) = media.requireValue;

    final mediaDirs = ref.watch(mediaDirsProvider);
    final mediaDir = ref.watch(settingsProvider.select((s) => s.value?.mediaStorageDirectory));

    return [
      Text(AppLocalizations.of(context)!.localMediaInfo, style: Theme.of(context).textTheme.bodyLarge),
      Text(AppLocalizations.of(context)!.recordings(data.requireValue)),
      Text(AppLocalizations.of(context)!.filesWithSize(number, fileSizeHumanReadable(size))),
      if (!UniversalPlatform.isWeb)
        SwitchListTile(
          title: Text(AppLocalizations.of(context)!.downloadWhilePlaying),
          subtitle: Text(AppLocalizations.of(context)!.downloadWhilePlayingDescription),
          value: ref.watch(settingsProvider.select((s) => s.value?.downloadWhilePlaying ?? false)),
          onChanged: (bool? value) {
            ref.read(settingsProvider.notifier).updateDownloadWhilePlaying(value);
          },
          controlAffinity: ListTileControlAffinity.leading,
        ),
      OutlinedButton(
        child: Text(AppLocalizations.of(context)!.cleanStaleDownloadedMedia),
        onPressed: () async {
          if (_cleaningStaleMedia) return;
          // Taken before the await: the result is reported even if the screen is gone by then.
          final messenger = ScaffoldMessenger.of(context);
          final l10n = AppLocalizations.of(context)!;
          setState(() {
            _cleaningStaleMedia = true;
          });
          String message;
          try {
            final (number, size) = await ref.read(localMediaHousekeeperProvider.notifier).cleanStale();
            message = l10n.filesCleanedMessage(number, fileSizeHumanReadable(size));
          } on Object catch (err, st) {
            AppLoggers.media.e('Cleaning stale downloaded media failed', error: err, stackTrace: st);
            message = l10n.cleanStaleMediaFailed('$err');
          } finally {
            if (mounted) {
              setState(() {
                _cleaningStaleMedia = false;
              });
            }
          }
          messenger.showSnackBar(SnackBar(content: Text(message)));
        },
      ),
      OutlinedButton(
        child: Text(AppLocalizations.of(context)!.cleanAllDownloadedMedia),
        onPressed: () async {
          confirmDialog(context, AppLocalizations.of(context)!.areYouSure, AppLocalizations.of(context)!.deleteAllDownloadedMediaFiles, () async {
            final (number, size) = await ref.read(localMediaHousekeeperProvider.notifier).cleanAll();
            if (!context.mounted) return;
            ScaffoldMessenger.of(context).showSnackBar(SnackBar(
              content: Text(AppLocalizations.of(context)!.filesCleanedMessage(number, fileSizeHumanReadable(size))),
            ));
            Navigator.pop(context);
          });
        },
      ),
      OutlinedButton(
        key: const ValueKey('clean_all_metadata_button'),
        onPressed: _flushingMetadataCleanup
            ? null
            : () async {
                final l10n = AppLocalizations.of(context)!;
                final count = data.requireValue;
                final journal = ref.read(progressJournalProvider.notifier);
                await journal.ensureLoaded();
                if (!context.mounted) return;
                if (journal.pendingCountForActiveTenant() > 0) {
                  setState(() {
                    _flushingMetadataCleanup = true;
                  });
                  try {
                    await journal.flush(force: true).timeout(const Duration(seconds: 3));
                  } catch (e, st) {
                    AppLoggers.media.w('Pre-cleanup progress flush timed out or failed', error: e, stackTrace: st);
                  } finally {
                    if (mounted) {
                      setState(() {
                        _flushingMetadataCleanup = false;
                      });
                    }
                  }
                  if (!context.mounted) return;
                }
                final unsentCount = journal.pendingCountForActiveTenant();
                final message = unsentCount > 0
                    ? l10n.deleteAllMetadataUnsentWarning(count, unsentCount)
                    : l10n.deleteAllMetadataMessage(count);
                confirmDialog(context, l10n.areYouSure, message, () async {
                  final number = await ref.read(localDataProvider.notifier).cleanMetadata();
                  if (!context.mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                    content: Text(AppLocalizations.of(context)!.recordingsCleanedMessage(number)),
                  ));
                  Navigator.pop(context);
                });
              },
        child: Text(AppLocalizations.of(context)!.cleanAllMetadataForRecordings(data.requireValue)),
      ),
      if (mediaDirs.hasValue)
        DropdownButtonFormField<String>(
          decoration: InputDecoration(labelText: AppLocalizations.of(context)!.mediaDirectory),
          // A value outside the items fails an assertion; the settings already
          // fall back to an offered directory, so this only guards the screen.
          initialValue: mediaDirs.requireValue.contains(mediaDir) ? mediaDir : null,
          alignment: AlignmentDirectional.topStart,
          isExpanded: true,
          onChanged: (String? directory) {
            ref.read(settingsProvider.notifier).updateMediaStorageDirectory(directory ?? "");
          },
          items: [
            for (final d in mediaDirs.requireValue) DropdownMenuItem(value: d, child: Text(d, overflow: TextOverflow.ellipsis)),
          ],
        ),
      if (sp.hasValue) Text(AppLocalizations.of(context)!.dataLocalPath(sp.requireValue.data().path)),
      if (sp.hasValue) Text(AppLocalizations.of(context)!.downloadedLocalMediaPath(sp.requireValue.media().path)),
      if (_cleaningStaleMedia)
        Padding(
          padding: const EdgeInsets.all(8.0),
          child: Wrap(spacing: 8.0, crossAxisAlignment: WrapCrossAlignment.center, children: [
            const CircularProgressIndicator(),
            Text(AppLocalizations.of(context)!.cleaningStaleMediaLocalFiles),
          ]),
        ),
    ];
  }
}

class BackFromSettingsIntent extends Intent {
  const BackFromSettingsIntent();
}
