import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:universal_platform/universal_platform.dart';

import '../api/tags_riverpod.dart';
import '../keyboard_shortcuts.dart';
import '../localization/app_localizations.dart';
import '../model/recording_info.dart';
import '../model/tag.dart';

/// Maps a [TagNameValidationError] to its localized user-facing message.
String? localizeTagValidationError(AppLocalizations l10n, TagNameValidationError? error) {
  return switch (error) {
    null => null,
    TagNameValidationError.empty => l10n.tagErrorEmpty,
    TagNameValidationError.tooLong => l10n.tagErrorTooLong,
    TagNameValidationError.invalidCharacters => l10n.tagErrorInvalidChars,
  };
}

/// Result returned by [showTagPicker]: either an existing [Tag] selected from
/// autocomplete suggestions, or a validated [newTagName] to create & attach.
class TagPickerSelection {
  final Tag? existingTag;
  final String? newTagName;

  const TagPickerSelection.existing(Tag tag)
      : existingTag = tag,
        newTagName = null;

  const TagPickerSelection.create(String name)
      : existingTag = null,
        newTagName = name;
}

/// Opens the tag autocomplete / create-on-the-fly picker as a modal bottom sheet
/// on mobile (`Android`/`iOS`) and as a dialog on desktop/web.
Future<TagPickerSelection?> showTagPicker({
  required BuildContext context,
  required WidgetRef ref,
  required RecordingInfo recording,
}) {
  final attachedIds = {for (final t in recording.tags) t.id};
  final attachedNames = {for (final t in recording.tags) t.name.toLowerCase()};
  final isMobile = UniversalPlatform.isAndroid || UniversalPlatform.isIOS;

  if (isMobile) {
    return showModalBottomSheet<TagPickerSelection>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) => Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.of(sheetContext).viewInsets.bottom,
        ),
        child: _TagPickerBody(
          attachedTagIds: attachedIds,
          attachedTagNames: attachedNames,
          isDialog: false,
        ),
      ),
    );
  }

  return showDialog<TagPickerSelection>(
    context: context,
    builder: (dialogContext) => DialogShortcuts(
      child: AlertDialog(
        contentPadding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
        title: Text(AppLocalizations.of(dialogContext)!.addTagTitle),
        content: SizedBox(
          width: 360,
          child: _TagPickerBody(
            attachedTagIds: attachedIds,
            attachedTagNames: attachedNames,
            isDialog: true,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: Text(AppLocalizations.of(dialogContext)!.cancel),
          ),
        ],
      ),
    ),
  );
}

class _TagPickerBody extends ConsumerStatefulWidget {
  const _TagPickerBody({
    required this.attachedTagIds,
    required this.attachedTagNames,
    required this.isDialog,
  });

  final Set<String> attachedTagIds;
  final Set<String> attachedTagNames;
  final bool isDialog;

  @override
  ConsumerState<_TagPickerBody> createState() => _TagPickerBodyState();
}

class _TagPickerBodyState extends ConsumerState<_TagPickerBody> {
  final TextEditingController _controller = TextEditingController();
  String? _errorText;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submitInput(List<Tag> unattachedTags) {
    final l10n = AppLocalizations.of(context)!;
    final raw = _controller.text;
    final error = TagNameValidator.validate(raw);
    if (error != null) {
      setState(() => _errorText = localizeTagValidationError(l10n, error));
      return;
    }

    final normalized = TagNameValidator.normalize(raw);
    final lower = normalized.toLowerCase();
    if (widget.attachedTagNames.contains(lower)) {
      Navigator.of(context).pop();
      return;
    }
    for (final tag in unattachedTags) {
      if (tag.name.toLowerCase() == lower) {
        Navigator.of(context).pop(TagPickerSelection.existing(tag));
        return;
      }
    }
    Navigator.of(context).pop(TagPickerSelection.create(normalized));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final tagsState = ref.watch(tagsProvider).value ?? const TagsState();
    final unattached = tagsState.tags
        .where((t) => !widget.attachedTagIds.contains(t.id))
        .toList();

    final query = _controller.text.trim().toLowerCase();
    final filtered = query.isEmpty
        ? unattached
        : unattached.where((t) => t.name.toLowerCase().contains(query)).toList();

    final normalizedInput = TagNameValidator.normalize(_controller.text);
    final lowerInput = normalizedInput.toLowerCase();
    final hasExactMatch = tagsState.tags.any(
          (t) => t.name.toLowerCase() == lowerInput,
        ) ||
        widget.attachedTagNames.contains(lowerInput);
    final canCreateOption = normalizedInput.isNotEmpty && !hasExactMatch;

    return Padding(
      padding: widget.isDialog
          ? EdgeInsets.zero
          : const EdgeInsets.fromLTRB(16, 16, 16, 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!widget.isDialog) ...[
            Text(
              l10n.addTagTitle,
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 12),
          ],
          TextField(
            controller: _controller,
            autofocus: widget.isDialog,
            decoration: InputDecoration(
              hintText: l10n.tagNameHint,
              errorText: _errorText,
              suffixIcon: IconButton(
                icon: const Icon(Icons.check),
                tooltip: l10n.addButton,
                onPressed: () => _submitInput(unattached),
              ),
            ),
            textInputAction: TextInputAction.done,
            onChanged: (_) {
              setState(() {
                if (_errorText != null) _errorText = null;
              });
            },
            onSubmitted: (_) => _submitInput(unattached),
          ),
          const SizedBox(height: 8),
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 240),
            child: ListView(
              shrinkWrap: true,
              children: [
                if (canCreateOption)
                  ListTile(
                    dense: true,
                    leading: const Icon(Icons.add),
                    title: Text(l10n.createAndAttachTag(normalizedInput)),
                    onTap: () => _submitInput(unattached),
                  ),
                for (final tag in filtered)
                  ListTile(
                    dense: true,
                    leading: const Icon(Icons.label_outline),
                    title: Text(tag.name),
                    trailing: Text(
                      '${tag.recordingCount}',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    onTap: () => Navigator.of(context).pop(TagPickerSelection.existing(tag)),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
