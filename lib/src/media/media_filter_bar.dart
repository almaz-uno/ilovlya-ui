import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:universal_platform/universal_platform.dart';

import '../api/media_list_riverpod.dart';
import '../api/tags_riverpod.dart';
import '../localization/app_localizations.dart';
import '../model/recording_info.dart';
import '../model/tag.dart';
import '../settings/settings_provider.dart';

/// Horizontally scrollable unified filter strip pinned above [RefreshIndicator]
/// in [MediaListViewRiverpod].
class MediaFilterBar extends ConsumerWidget {
  const MediaFilterBar({
    this.onClearSearch,
    super.key,
  });

  final VoidCallback? onClearSearch;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settingsAsync = ref.watch(settingsProvider);
    if (!settingsAsync.hasValue) {
      return const SizedBox.shrink();
    }
    final settings = settingsAsync.requireValue;
    final filter = ref.watch(mediaListFilterProvider);
    final tagsState = ref.watch(tagsProvider).value ?? const TagsState();
    final rawList = ref.watch(rawMediaListProvider).value ?? const <RecordingInfo>[];
    final fallbackList = rawList.isNotEmpty
        ? rawList
        : (ref.watch(mediaListProvider).value ?? const <RecordingInfo>[]);

    final extractors = _collectExtractors(fallbackList);
    final hasAnyMediaKind = fallbackList.any((r) => r.mediaKind.isNotEmpty);
    final showMediaKindChips = tagsState.supported && hasAnyMediaKind;
    final displayTags = _collectTags(tagsState.tags, fallbackList);
    final showTagSection = tagsState.supported || displayTags.isNotEmpty;
    final l10n = AppLocalizations.of(context)!;
    final isWeb = UniversalPlatform.isWeb;

    final chips = <Widget>[
      FilterChip(
        visualDensity: VisualDensity.compact,
        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
        label: Text(l10n.filterSeen),
        selected: settings.showSeen,
        onSelected: (_) => ref.read(settingsProvider.notifier).toggleShowSeen(),
      ),
      FilterChip(
        visualDensity: VisualDensity.compact,
        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
        label: Text(l10n.filterHidden),
        selected: settings.showHidden,
        onSelected: (_) => ref.read(settingsProvider.notifier).toggleShowHidden(),
      ),
      if (!isWeb)
        FilterChip(
          visualDensity: VisualDensity.compact,
          materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
          label: Text(l10n.filterLocal),
          selected: settings.withLocalFile,
          onSelected: (_) => ref.read(settingsProvider.notifier).toggleWithLocalFile(),
        ),
      FilterChip(
        visualDensity: VisualDensity.compact,
        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
        label: Text(l10n.filterServer),
        selected: settings.withServerFile,
        onSelected: (_) => ref.read(settingsProvider.notifier).toggleWithServerFile(),
      ),
      if (showMediaKindChips) ...[
        FilterChip(
          visualDensity: VisualDensity.compact,
          materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
          label: Text(l10n.filterAudio),
          selected: filter.mediaKind == 'audio',
          onSelected: (_) => ref.read(mediaListFilterProvider.notifier).toggleMediaKind('audio'),
        ),
        FilterChip(
          visualDensity: VisualDensity.compact,
          materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
          label: Text(l10n.filterVideo),
          selected: filter.mediaKind == 'video',
          onSelected: (_) => ref.read(mediaListFilterProvider.notifier).toggleMediaKind('video'),
        ),
      ],
      if (extractors.isNotEmpty || filter.extractor != null)
        PopupMenuButton<String>(
          tooltip: l10n.filterExtractor,
          onSelected: (value) {
            ref.read(mediaListFilterProvider.notifier).setExtractor(value.isEmpty ? null : value);
          },
          itemBuilder: (context) => [
            PopupMenuItem<String>(
              value: '',
              child: Row(
                children: [
                  Icon(filter.extractor == null ? Icons.check : null, size: 18),
                  const SizedBox(width: 8),
                  Text(l10n.allExtractors),
                ],
              ),
            ),
            for (final ext in extractors)
              PopupMenuItem<String>(
                value: ext,
                child: Row(
                  children: [
                    Icon(
                      filter.extractor?.toLowerCase() == ext.toLowerCase() ? Icons.check : null,
                      size: 18,
                    ),
                    const SizedBox(width: 8),
                    Text(ext),
                  ],
                ),
              ),
          ],
          child: ExcludeFocus(
            child: IgnorePointer(
              child: FilterChip(
                visualDensity: VisualDensity.compact,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                label: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(filter.extractor ?? l10n.filterExtractor),
                    const SizedBox(width: 2),
                    const Icon(Icons.arrow_drop_down, size: 16),
                  ],
                ),
                selected: filter.extractor != null,
                onSelected: (_) {},
              ),
            ),
          ),
        ),
      if (showTagSection) ...[
        const SizedBox(
          height: 24,
          child: VerticalDivider(width: 8, thickness: 1),
        ),
        FilterChip(
          visualDensity: VisualDensity.compact,
          materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
          label: Text(l10n.filterUntagged),
          selected: filter.untaggedOnly,
          onSelected: (_) => ref.read(mediaListFilterProvider.notifier).toggleUntagged(),
        ),
        for (final tag in displayTags)
          FilterChip(
            visualDensity: VisualDensity.compact,
            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            label: Text(tag.name),
            selected: filter.selectedTagIds.contains(tag.id),
            onSelected: (_) => ref.read(mediaListFilterProvider.notifier).toggleTag(tag.id),
          ),
      ],
      if (filter.hasActiveSessionFilters)
        ActionChip(
          visualDensity: VisualDensity.compact,
          materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
          avatar: const Icon(Icons.clear, size: 16),
          label: Text(l10n.clearFilters),
          onPressed: () {
            ref.read(mediaListFilterProvider.notifier).resetSessionFilters();
            onClearSearch?.call();
          },
        ),
    ];

    return Material(
      color: Theme.of(context).colorScheme.surface,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 8.0, vertical: 6.0),
        child: Row(
          children: [
            for (var i = 0; i < chips.length; i++) ...[
              if (i > 0) const SizedBox(width: 6.0),
              chips[i],
            ],
          ],
        ),
      ),
    );
  }

  List<String> _collectExtractors(List<RecordingInfo> recordings) {
    final byLower = <String, String>{};
    for (final r in recordings) {
      final trimmed = r.extractor.trim();
      if (trimmed.isEmpty) continue;
      byLower.putIfAbsent(trimmed.toLowerCase(), () => trimmed);
    }
    return byLower.values.toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
  }

  List<TagRef> _collectTags(List<Tag> catalog, List<RecordingInfo> recordings) {
    final byId = <String, TagRef>{
      for (final tag in catalog) tag.id: tag.toRef(),
    };
    for (final r in recordings) {
      for (final t in r.tags) {
        if (t.id.isNotEmpty) {
          byId.putIfAbsent(t.id, () => t);
        }
      }
    }
    final list = byId.values.toList()
      ..sort((a, b) => TagNameValidator.compareNames(a.name, b.name));
    return list;
  }
}
