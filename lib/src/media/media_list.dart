import 'dart:async';
import 'dart:io';

import 'package:animated_search_bar/animated_search_bar.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:universal_platform/universal_platform.dart';

import '../api/api_riverpod.dart';
import '../api/server_access_riverpod.dart';
import '../api/exceptions.dart';
import '../api/local_download_task_riverpod.dart';
import '../api/media_list_riverpod.dart';
import '../api/recording_mutation_riverpod.dart';
import '../api/thumbnail_riverpod.dart';
import '../localization/app_localizations.dart';
import '../keyboard_shortcuts.dart';
import '../model/recording_info.dart';
import '../model/tag.dart';
import '../settings/settings_provider.dart';
import '../settings/settings_view.dart';
import '../utils/logger_provider.dart';
import 'format.dart';
import 'intents.dart';
import 'media_add.dart';
import 'media_details.dart';
import 'media_filter_bar.dart';
import 'media_kit/audio_handler.dart';

String mediaListErrorMessage(AppLocalizations l10n, Object? error) {
  if (error is HttpStatusError && error.statusCode == HttpStatus.unauthorized) {
    return l10n.unauthorizedCheckTokenAndServer;
  }
  return '${l10n.recordingsLoadFailed}: $error';
}

Widget createThumb(WidgetRef ref, String url, {int? cacheWidth}) {
  late Widget thumbWidget;
  if (UniversalPlatform.isWeb) {
    thumbWidget = Image.network(
      url,
      isAntiAlias: true,
      filterQuality: FilterQuality.high,
      fit: BoxFit.fitWidth,
      cacheWidth: cacheWidth,
    );
  } else {
    final thumbProvider = ref.watch(thumbnailDataProvider(url));
    if (!thumbProvider.hasValue) {
      // Shimmer-like placeholder instead of CircularProgressIndicator
      thumbWidget = const _ThumbnailPlaceholder();
    } else {
      thumbWidget = Image.memory(
        thumbProvider.requireValue,
        fit: BoxFit.fitWidth,
        cacheWidth: cacheWidth,
      );
    }
  }

  return thumbWidget;
}

/// Shimmer-like placeholder for loading thumbnails - more performant than CircularProgressIndicator
class _ThumbnailPlaceholder extends StatelessWidget {
  const _ThumbnailPlaceholder();

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      width: double.infinity,
      height: 180,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: isDark
              ? [Colors.grey.shade800, Colors.grey.shade700, Colors.grey.shade800]
              : [Colors.grey.shade300, Colors.grey.shade200, Colors.grey.shade300],
          stops: const [0.0, 0.5, 1.0],
        ),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Icon(
        Icons.image_outlined,
        size: 48,
        color: isDark ? Colors.grey.shade600 : Colors.grey.shade400,
      ),
    );
  }
}

/// Whether the player plays: the list is not pulled meanwhile. Tests replace it, the player needing media_kit.
@visibleForTesting
bool Function() mediaListPlayerPlaying = () => MKPlayerHandler.player.state.playing;

class MediaListViewRiverpod extends ConsumerStatefulWidget {
  const MediaListViewRiverpod({super.key});

  @override
  ConsumerState<MediaListViewRiverpod> createState() => _MediaListViewRiverpodState();
}

class _MediaListViewRiverpodState extends ConsumerState<MediaListViewRiverpod> {
  StreamSubscription? _updatePullSubs;
  Timer? _searchDebounce;
  final ScrollController _scrollController = ScrollController();
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _screenFocusNode = FocusNode(debugLabel: 'recordings list');
  String? _selectedRecordingId;
  final Map<String, GlobalKey> _rowKeys = {};
  final Map<String, FocusNode> _rowFocusNodes = {};

  static const _updatePullPeriod = Duration(seconds: 30);
  static const _searchDebouncePeriod = Duration(milliseconds: 150);

  @override
  void initState() {
    super.initState();

    // The server is polled only with a token it has not refused (#211). Whenever there is a server and a token to poll
    // that were not polled just before — the settings have loaded, the server URL or the token has changed, a refusal
    // has been lifted — the list is pulled at once; the tenant follows, the build watching it only while it may poll.
    ref.listenManual(serverAccessProvider.select((a) => a.canPoll ? (a.serverUrl, a.token) : null), (previous, polled) {
      if (polled != null && polled != previous) _refreshList(force: previous != null);
    }, fireImmediately: true);

    _updatePullSubs = Stream.periodic(_updatePullPeriod).listen((event) {
      if (!ref.read(serverAccessProvider).canPoll) return;
      if (mediaListPlayerPlaying()) {
        AppLoggers.ui.d('Skip pull list while playing');
        return;
      }
      _refreshList();
      ref.invalidate(getTenantProvider);
    });
  }

  /// Refreshes the list from the server; the returned future never completes with an error.
  /// The error is already logged by [MediaListNotifier], so it is only noted here to keep it
  /// from escaping as an unhandled exception. The next periodic pull retries.
  Future<void> _refreshList({bool force = false}) async {
    try {
      await ref.read(mediaListProvider.notifier).refreshFromServer(force: force);
    } catch (e) {
      AppLoggers.ui.w('Media list refresh failed: $e');
    }
  }

  @override
  void deactivate() {
    _updatePullSubs?.cancel();
    super.deactivate();
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _searchController.dispose();
    _screenFocusNode.dispose();
    for (final node in _rowFocusNodes.values) {
      node.dispose();
    }
    _scrollController.dispose();
    super.dispose();
  }

  void _onSearchChanged(String value) {
    if (!mounted) return;
    _searchDebounce?.cancel();
    if (_searchController.text != value) return;
    if (value.isEmpty) {
      ref.read(searchPhraseProvider.notifier).setPhrase('');
      return;
    }
    _searchDebounce = Timer(_searchDebouncePeriod, () {
      if (!mounted) return;
      if (_searchController.text != value) return;
      ref.read(searchPhraseProvider.notifier).setPhrase(value);
    });
  }

  void _clearSearchInput() {
    _searchDebounce?.cancel();
    _searchController.clear();
  }

  void _resetSessionFilters() {
    _clearSearchInput();
    ref.read(mediaListFilterProvider.notifier).resetSessionFilters();
  }

  void _focusScreenWhenPointerLeavesSearch(PointerDownEvent event) {
    final focusedContext = FocusManager.instance.primaryFocus?.context;
    if (focusedContext == null || !isTextInputFocused()) return;
    final renderObject = focusedContext.findRenderObject();
    if (renderObject is RenderBox && renderObject.hasSize) {
      final rect = renderObject.localToGlobal(Offset.zero) & renderObject.size;
      if (rect.contains(event.position)) return;
    }
    _screenFocusNode.requestFocus();
  }

  void _scrollDown() {
    if (!_scrollController.hasClients) return;
    _scrollController.animateTo(
      _scrollController.position.maxScrollExtent,
      duration: const Duration(seconds: 2),
      curve: Curves.fastOutSlowIn,
    );
  }

  void _scrollUp() {
    if (!_scrollController.hasClients) return;
    _scrollController.animateTo(
      _scrollController.position.minScrollExtent,
      duration: const Duration(seconds: 2),
      curve: Curves.fastOutSlowIn,
    );
  }

  void _selectRecording(String recordingId, List<RecordingInfo> recordings) {
    if (_selectedRecordingId != recordingId) {
      setState(() => _selectedRecordingId = recordingId);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final rowContext = _rowKeys[recordingId]?.currentContext;
      if (rowContext != null) {
        Scrollable.ensureVisible(rowContext, duration: const Duration(milliseconds: 150), alignment: 0.5);
        _rowFocusNodes[recordingId]?.requestFocus();
      } else if (_scrollController.hasClients && recordings.length > 1) {
        final index = recordings.indexWhere((r) => r.id == recordingId);
        final estimatedOffset = _scrollController.position.maxScrollExtent * index / (recordings.length - 1);
        _scrollController.animateTo(estimatedOffset, duration: const Duration(milliseconds: 150), curve: Curves.easeOut).then((_) {
          if (mounted) _rowFocusNodes[recordingId]?.requestFocus();
        });
      }
    });
  }

  void _moveSelection(int delta, List<RecordingInfo> recordings) {
    if (recordings.isEmpty) return;
    final currentIndex = recordings.indexWhere((r) => r.id == _selectedRecordingId);
    final nextIndex = currentIndex < 0 ? 0 : (currentIndex + delta).clamp(0, recordings.length - 1);
    _selectRecording(recordings[nextIndex].id, recordings);
  }

  void _selectEnd(List<RecordingInfo> recordings) {
    if (recordings.isEmpty) return;
    _selectRecording(recordings.last.id, recordings);
  }

  void _selectHome(List<RecordingInfo> recordings) {
    if (recordings.isEmpty) return;
    _selectRecording(recordings.first.id, recordings);
  }

  void _openSelected(BuildContext context, AsyncValue<List<RecordingInfo>> mediaList) {
    if (!mediaList.hasValue || mediaList.requireValue.isEmpty) return;
    final selected = mediaList.requireValue.where((r) => r.id == _selectedRecordingId);
    if (selected.isEmpty) return;
    final item = selected.first;
    Navigator.restorablePushNamed(context, MediaDetailsView.routeName(item.id), arguments: item.id);
  }

  @override
  Widget build(BuildContext context) {
    final mediaList = ref.watch(mediaListProvider);
    final settings = ref.watch(settingsProvider);
    final filter = ref.watch(mediaListFilterProvider);
    final primary = Theme.of(context).colorScheme.primary;
    final access = ref.watch(serverAccessProvider);
    // Without a token, or with one the server refused, the tenant is not asked for: the user is told to check the
    // token instead of being shown a list that silently stays as it was.
    final tenant = access.canPoll ? ref.watch(getTenantProvider) : null;
    String usageInfo = "";
    if (access.noToken || access.rejected) {
      usageInfo = AppLocalizations.of(context)!.unauthorizedCheckTokenAndServer;
    } else if (tenant != null && tenant.hasValue) {
      final t = tenant.requireValue;
      final storeStr = t.storeUsage > 0 ? " 🏠${t.localUsageStr()}/☁️${t.storeUsageStr()} " : "";

      usageInfo = AppLocalizations.of(context)!.quotaUsageInfo(
        t.quotaStr(),
        t.usageStr(),
        t.files,
        t.freeStr(),
        storeStr,
      );
    }

    return ScreenShortcuts(
      shortcuts: <ShortcutActivator, Intent>{
        SingleActivator(LogicalKeyboardKey.keyR): RefreshIntent(),
        SingleActivator(LogicalKeyboardKey.f5): RefreshIntent(),
        SingleActivator(LogicalKeyboardKey.home): NavigateHomeIntent(),
        SingleActivator(LogicalKeyboardKey.end): NavigateEndIntent(),
        if (isDesktopKeyboardPlatform) ...{
          SingleActivator(LogicalKeyboardKey.arrowUp, includeRepeats: false): SelectPreviousIntent(),
          SingleActivator(LogicalKeyboardKey.arrowDown, includeRepeats: false): SelectNextIntent(),
          SingleActivator(LogicalKeyboardKey.keyK, includeRepeats: false): SelectPreviousIntent(),
          SingleActivator(LogicalKeyboardKey.keyJ, includeRepeats: false): SelectNextIntent(),
          SingleActivator(LogicalKeyboardKey.enter, includeRepeats: false): OpenSelectedIntent(),
          SingleActivator(LogicalKeyboardKey.numpadEnter, includeRepeats: false): OpenSelectedIntent(),
          const CharacterActivator('+'): AddMediaIntent(),
          SingleActivator(LogicalKeyboardKey.add): AddMediaIntent(),
          SingleActivator(LogicalKeyboardKey.numpadAdd): AddMediaIntent(),
          SingleActivator(LogicalKeyboardKey.insert): PasteMediaIntent(),
          SingleActivator(LogicalKeyboardKey.keyV, control: true): PasteMediaIntent(),
          if (isMacKeyboardPlatform) SingleActivator(LogicalKeyboardKey.keyV, meta: true): PasteMediaIntent(),
          if (isMacKeyboardPlatform) SingleActivator(LogicalKeyboardKey.comma, meta: true): OpenSettingsIntent(),
          if (!isMacKeyboardPlatform) SingleActivator(LogicalKeyboardKey.comma, control: true): OpenSettingsIntent(),
          SingleActivator(LogicalKeyboardKey.escape, includeRepeats: false): FocusMediaListIntent(),
        },
      },
      ignoreWhenActivateFocused: const {OpenSelectedIntent},
      allowedWhenTextInputFocused: const {FocusMediaListIntent},
      actions: <Type, Action<Intent>>{
          RefreshIntent: CallbackAction<RefreshIntent>(
            onInvoke: (intent) {
              _refreshList(force: true);
              return null;
            },
          ),
          NavigateHomeIntent: CallbackAction<NavigateHomeIntent>(
            onInvoke: (intent) {
            _selectHome(mediaList.value ?? const []);
              return null;
            },
          ),
          NavigateEndIntent: CallbackAction<NavigateEndIntent>(
            onInvoke: (intent) {
            _selectEnd(mediaList.value ?? const []);
              return null;
            },
          ),
        SelectPreviousIntent: CallbackAction<SelectPreviousIntent>(onInvoke: (_) {
          _moveSelection(-1, mediaList.value ?? const []);
          return null;
        }),
        SelectNextIntent: CallbackAction<SelectNextIntent>(onInvoke: (_) {
          _moveSelection(1, mediaList.value ?? const []);
          return null;
        }),
        OpenSelectedIntent: CallbackAction<OpenSelectedIntent>(onInvoke: (_) {
          _openSelected(context, mediaList);
          return null;
        }),
        AddMediaIntent: CallbackAction<AddMediaIntent>(onInvoke: (_) {
          Navigator.restorablePushNamed(context, MediaAddView.routeName(false));
          return null;
        }),
        PasteMediaIntent: CallbackAction<PasteMediaIntent>(onInvoke: (_) {
          Navigator.restorablePushNamed(context, MediaAddView.routeName(true));
          return null;
        }),
        OpenSettingsIntent: CallbackAction<OpenSettingsIntent>(onInvoke: (_) {
          Navigator.restorablePushNamed(context, SettingsView.routeName);
          return null;
        }),
        FocusMediaListIntent: CallbackAction<FocusMediaListIntent>(onInvoke: (_) {
          _screenFocusNode.requestFocus();
          return null;
        }),
      },
      help: [
        ShortcutHelpEntry('↑ / k', AppLocalizations.of(context)!.selectPreviousRecording),
        ShortcutHelpEntry('↓ / j', AppLocalizations.of(context)!.selectNextRecording),
        ShortcutHelpEntry('Enter', AppLocalizations.of(context)!.openSelectedRecording),
        ShortcutHelpEntry('+', AppLocalizations.of(context)!.addArbitraryMedia),
        ShortcutHelpEntry('r / F5', AppLocalizations.of(context)!.refreshList),
        ShortcutHelpEntry('Home / End', AppLocalizations.of(context)!.selectFirstLastRecording),
        ShortcutHelpEntry(isMacKeyboardPlatform ? 'Insert / Cmd+V' : 'Insert / Ctrl+V', AppLocalizations.of(context)!.addFromClipboard),
        ShortcutHelpEntry(isMacKeyboardPlatform ? 'Cmd+,' : 'Ctrl+,', AppLocalizations.of(context)!.settings),
      ],
        child: Focus(
        focusNode: _screenFocusNode,
        autofocus: true,
        onKeyEvent: (_, event) {
          if (event is KeyDownEvent && event.logicalKey == LogicalKeyboardKey.escape && isTextInputFocused()) {
            _screenFocusNode.requestFocus();
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: Listener(
          onPointerDown: _focusScreenWhenPointerLeavesSearch,
          child: SafeArea(
            top: false,
            child: Scaffold(
              appBar: AppBar(
                title: AnimatedSearchBar(
                  label: AppLocalizations.of(context)!.search,
                  controller: _searchController,
                  duration: Duration.zero,
                  labelAlignment: Alignment.centerLeft,
                  onClose: _screenFocusNode.requestFocus,
                  searchStyle: TextStyle(
                    color: Theme.of(context).colorScheme.onSurface),
                  cursorColor: Theme.of(context).colorScheme.primary,
                  onChanged: _onSearchChanged,
                ),
                actions: [
                  IconButton(
                      icon: const Icon(Icons.refresh),
                      tooltip: AppLocalizations.of(context)!.refreshList,
                      onPressed: () => _refreshList(force: true)),
                  PopupMenuButton<String>(
                      tooltip: AppLocalizations.of(context)!.moreOptions,
                      icon: Badge(
                        isLabelVisible: filter.hasActiveSessionFilters,
                        label: Text('${filter.activeFilterCount}'),
                        child: const Icon(Icons.more_vert),
                      ),
                      onSelected: (String choice) {
                        switch (choice) {
                          case "sort_by_created_at":
                            ref.read(settingsProvider.notifier).updateSortBy("created_at");
                          case "sort_by_updated_at":
                            ref.read(settingsProvider.notifier).updateSortBy("updated_at");
                        }
                      },
                      itemBuilder: (BuildContext context) {
                        var menuItems = <PopupMenuItem<String>>[];
                        menuItems.add(
                          PopupMenuItem<String>(
                            value: "sort_by_created_at",
                            child: Row(
                              children: [
                                Icon(settings.requireValue.sortBy == "created_at" ? Icons.check : null, color: primary),
                                Flexible(child: Text(AppLocalizations.of(context)!.sortByCreated, style: TextStyle(color: primary)))
                            ])));
                        menuItems.add(
                          PopupMenuItem<String>(
                            value: "sort_by_updated_at",
                            child: Row(
                              children: [
                                Icon(settings.requireValue.sortBy == "updated_at" ? Icons.check : null, color: primary),
                                Flexible(child: Text(AppLocalizations.of(context)!.sortByUpdated, style: TextStyle(color: primary)))
                            ])));
                        return menuItems;
                      }),
                  IconButton(
                    icon: const Icon(Icons.settings),
                    tooltip: AppLocalizations.of(context)!.settings,
                    onPressed: () => Navigator.restorablePushNamed(context, SettingsView.routeName)),
                ],
              ),
              floatingActionButton: Wrap(
                spacing: 8.0,
                children: [
                  FloatingActionButton.small(
                    heroTag: "add_media",
                    tooltip: AppLocalizations.of(context)!.addArbitraryMedia,
                    onPressed: () => Navigator.restorablePushNamed(context, MediaAddView.routeName(false)),
                    child: const Icon(Icons.add)),
                  FloatingActionButton.small(
                    heroTag: "add_from_clipboard",
                    tooltip: AppLocalizations.of(context)!.addFromClipboard,
                    onPressed: () => Navigator.restorablePushNamed(context, MediaAddView.routeName(true)),
                    child: const Icon(Icons.content_paste_go_rounded)),
                  FloatingActionButton.small(
                    heroTag: "scroll_up",
                    tooltip: AppLocalizations.of(context)!.scrollUp,
                    onPressed: _scrollUp,
                    child: const Icon(Icons.arrow_upward)),
                  FloatingActionButton.small(
                    heroTag: "scroll_down",
                    tooltip: AppLocalizations.of(context)!.scrollDown,
                    onPressed: _scrollDown,
                    child: const Icon(Icons.arrow_downward)),
                ],
              ),
              bottomNavigationBar: SafeArea(
                child: Text(usageInfo, textAlign: TextAlign.center)),
              body: Column(
                children: [
                  MediaFilterBar(onClearSearch: _clearSearchInput),
                  Expanded(
                    child: RefreshIndicator(
                      onRefresh: () => _refreshList(force: true),
                      child: Stack(
                        children: [
                          if (mediaList.isLoading) const LinearProgressIndicator(),
                          _buildRecordingsList(context, mediaList),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildRecordingsList(BuildContext context, AsyncValue<List<RecordingInfo>> mediaList) {
    final setting = ref.watch(settingsProvider);

    if (mediaList.hasError) {
      return ErrorWidget(mediaListErrorMessage(AppLocalizations.of(context)!, mediaList.error));
    }

    if (!mediaList.hasValue) {
      return Center(child: Text(AppLocalizations.of(context)!.loadingInProgress));
    }

    if (mediaList.requireValue.isEmpty) {
      final hasSessionFilters = ref.watch(mediaListFilterProvider.select((f) => f.hasActiveSessionFilters));
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(AppLocalizations.of(context)!.noRecordingsCheckFilters),
            if (hasSessionFilters) ...[
              const SizedBox(height: 8),
              TextButton(
                onPressed: _resetSessionFilters,
                child: Text(AppLocalizations.of(context)!.resetFilters),
              ),
            ],
          ],
        ),
      );
    }

    final visibleIds = mediaList.requireValue.map((recording) => recording.id).toSet();
    _rowKeys.removeWhere((id, _) => !visibleIds.contains(id));
    final staleFocusIds = _rowFocusNodes.keys.where((id) => !visibleIds.contains(id)).toList();
    for (final id in staleFocusIds) {
      final node = _rowFocusNodes.remove(id)!;
      WidgetsBinding.instance.addPostFrameCallback((_) => node.dispose());
    }

    return ListView.builder(
      controller: _scrollController,
      scrollDirection: Axis.vertical,
      itemCount: mediaList.requireValue.length,
      itemBuilder: (BuildContext context, int index) {
        var item = mediaList.requireValue[index];
        final selected = isDesktopKeyboardPlatform && item.id == _selectedRecordingId;
        var dur = Duration(seconds: item.duration);
        var opacity = item.seenAt == null ? 1.0 : 0.5;
        if (item.hiddenAt != null) {
          opacity = 0.25;
        }
        // final TextStyle? textStyle = item.hiddenAt != null ? const TextStyle(decoration: TextDecoration.lineThrough) : null;
        var viewedSrt = item.position == 0 ? "" : " (${formatDuration(Duration(seconds: item.position))})";

        List<Widget> right = [];

        final tt = ref.watch(localDTProvider);
        for (final did in item.downloads) {
          if (!tt.containsKey(did) || tt[did]?.status?.isFinalState == true) {
            continue;
          }
          right.add(Padding(
            padding: const EdgeInsets.all(8.0),
            child: CircularProgressIndicator(value: tt[did]?.progress),
          ));
        }

        right += [
          RecordingMutationIndicator(recordingId: item.id),
          if (item.hiddenAt != null) const Icon(Icons.visibility_off_outlined),
          if (item.hasLocalFile) const Icon(Icons.download_done),
          if (item.hasFile) const Icon(Icons.flag_circle_outlined),
        ];

        final dt = setting.requireValue.sortBy == "updated_at" ? item.updatedAt : item.createdAt;

        // Use ColorFiltered or alpha in text styles instead of Opacity widget for better performance
        final textColor = Theme.of(context).textTheme.bodyMedium?.color?.withValues(alpha: opacity);
        final subtitleColor = Theme.of(context).textTheme.bodySmall?.color?.withValues(alpha: opacity);

        return Focus(
          focusNode: _rowFocusNodes.putIfAbsent(item.id, () => FocusNode(debugLabel: 'recording row ${item.id}')),
          skipTraversal: true,
          onFocusChange: (hasFocus) {
            if (hasFocus && _selectedRecordingId != item.id) {
              setState(() => _selectedRecordingId = item.id);
            }
          },
          child: Column(
          key: _rowKeys.putIfAbsent(item.id, GlobalKey.new),
          children: [
            ListTile(
              selected: selected,
              selectedTileColor: Theme.of(context).colorScheme.primary.withValues(alpha: 0.12),
              leading: SizedBox(
                width: 100, // alignment
                child: Center(
                  child: opacity < 1.0
                      ? ColorFiltered(
                          colorFilter: ColorFilter.mode(
                            Colors.grey.withValues(alpha: 1.0 - opacity),
                            BlendMode.srcATop,
                          ),
                          child: createThumb(ref, item.thumbnailUrl),
                        )
                      : createThumb(ref, item.thumbnailUrl),
                ),
              ),
              title: Text(
                "${item.title} ∙ ${formatDuration(dur)}$viewedSrt",
                style: TextStyle(color: selected ? Theme.of(context).colorScheme.primary : textColor),
              ),
              subtitle: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    "${item.uploader} ∙ ${item.extractor} • ${formatDate(dt)} (${since(dt, true, Localizations.localeOf(context).languageCode)})",
                    style: TextStyle(color: subtitleColor),
                  ),
                  if (item.tags.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 4.0),
                      child: _buildRowTagChips(context, item.tags, opacity),
                    ),
                ],
              ),
              trailing: right.isEmpty ? null : Wrap(children: right),
              onTap: () {
                _screenFocusNode.requestFocus();
                setState(() => _selectedRecordingId = item.id);
                Navigator.restorablePushNamed(context, MediaDetailsView.routeName(item.id), arguments: item.id);
              },
            ),
            LinearProgressIndicator(
              backgroundColor: const Color.fromARGB(127, 158, 158, 158),
              value: item.duration == 0 ? null : item.position / item.duration,
            ),
          ],
          ),
        );
      },
    );
  }

  /// Renders up to 3 compact Material Design 3 theme tag chips plus a `+N`
  /// overflow badge following the row's seen/hidden [opacity].
  Widget _buildRowTagChips(BuildContext context, List<TagRef> tags, double opacity) {
    const maxVisible = 3;
    final visible = tags.take(maxVisible).toList();
    final overflow = tags.length - visible.length;
    final colorScheme = Theme.of(context).colorScheme;
    final bgColor = colorScheme.surfaceContainerHighest.withValues(alpha: opacity);
    final fgColor = colorScheme.onSurfaceVariant.withValues(alpha: opacity);
    final borderColor = colorScheme.outlineVariant.withValues(alpha: opacity);
    final labelStyle = Theme.of(context).textTheme.labelSmall?.copyWith(color: fgColor);

    Widget chip(String text) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 6.0, vertical: 2.0),
          decoration: BoxDecoration(
            color: bgColor,
            borderRadius: BorderRadius.circular(6.0),
            border: Border.all(color: borderColor, width: 0.5),
          ),
          child: Text(text, style: labelStyle),
        );

    return Wrap(
      spacing: 4.0,
      runSpacing: 4.0,
      children: [
        for (final tag in visible) chip(tag.name),
        if (overflow > 0) chip('+$overflow'),
      ],
    );
  }
}
