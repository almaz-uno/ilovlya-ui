import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../api/exceptions.dart';
import '../api/server_access_riverpod.dart';
import '../api/tags_riverpod.dart';
import '../keyboard_shortcuts.dart';
import '../localization/app_localizations.dart';
import '../media/tag_picker_sheet.dart';
import '../model/tag.dart';

/// 4th tab ("Tags") in [SettingsView] managing the tenant's tag dictionary.
class TagsSettingsTab extends ConsumerStatefulWidget {
  const TagsSettingsTab({super.key});

  @override
  ConsumerState<TagsSettingsTab> createState() => _TagsSettingsTabState();
}

class _TagsSettingsTabState extends ConsumerState<TagsSettingsTab> {
  final TextEditingController _addController = TextEditingController();
  String? _addErrorText;
  bool _busy = false;
  bool _selectionMode = false;
  final Set<String> _selectedIds = {};

  @override
  void initState() {
    super.initState();
    Future.microtask(() {
      if (!mounted) return;
      if (ref.read(serverAccessProvider).canPoll) {
        ref.read(tagsProvider.notifier).refreshFromServer();
      }
    });
  }

  @override
  void dispose() {
    _addController.dispose();
    super.dispose();
  }

  List<String> _starterTags(AppLocalizations l10n) => [
        l10n.starterTagNews,
        l10n.starterTagFilms,
        l10n.starterTagCommentary,
        l10n.starterTagEntertainment,
        l10n.starterTagAudiobooks,
        l10n.starterTagMusic,
      ];

  Future<void> _submitAddTags() async {
    if (_busy) return;
    final l10n = AppLocalizations.of(context)!;
    final rawSegments = _addController.text
        .split(RegExp(r'[,\n]'))
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();

    if (rawSegments.isEmpty) {
      setState(() => _addErrorText = l10n.tagErrorEmpty);
      return;
    }

    for (final segment in rawSegments) {
      final err = TagNameValidator.validate(segment);
      if (err != null) {
        setState(() => _addErrorText = localizeTagValidationError(l10n, err));
        return;
      }
    }

    setState(() {
      _busy = true;
      _addErrorText = null;
    });

    try {
      if (rawSegments.length == 1) {
        await ref.read(tagsProvider.notifier).createTag(rawSegments.single);
      } else {
        await ref.read(tagsProvider.notifier).createTagsBatch(rawSegments);
      }
      if (!mounted) return;
      _addController.clear();
    } on HttpStatusError catch (e) {
      if (!mounted) return;
      if (e.isConflict) {
        setState(() => _addErrorText = l10n.tagErrorDuplicate);
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(l10n.tagMutationFailed('$e'))),
        );
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(l10n.tagMutationFailed('$e'))),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _showStarterSetDialog() async {
    final l10n = AppLocalizations.of(context)!;
    final presets = _starterTags(l10n);
    final selected = Set<String>.from(presets);

    final chosen = await showDialog<List<String>>(
      context: context,
      builder: (dialogContext) => DialogShortcuts(
        child: StatefulBuilder(
          builder: (context, setDialogState) => AlertDialog(
            title: Text(l10n.starterSetTitle),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(l10n.starterSetDescription),
                  const SizedBox(height: 8),
                  for (final preset in presets)
                    CheckboxListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: Text(preset),
                      value: selected.contains(preset),
                      onChanged: (checked) {
                        setDialogState(() {
                          if (checked == true) {
                            selected.add(preset);
                          } else {
                            selected.remove(preset);
                          }
                        });
                      },
                    ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(),
                child: Text(l10n.cancel),
              ),
              FilledButton(
                onPressed: selected.isEmpty
                    ? null
                    : () => Navigator.of(dialogContext).pop(
                          [for (final p in presets) if (selected.contains(p)) p],
                        ),
                child: Text(l10n.addButton),
              ),
            ],
          ),
        ),
      ),
    );

    if (chosen == null || chosen.isEmpty || !mounted) return;
    setState(() => _busy = true);
    try {
      await ref.read(tagsProvider.notifier).createTagsBatch(chosen);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(l10n.tagMutationFailed('$e'))),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _showRenameDialog(Tag tag) async {
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => DialogShortcuts(
        child: _RenameTagDialog(
          initialName: tag.name,
          onRename: (newName) async {
            if (mounted) setState(() => _busy = true);
            try {
              return await ref.read(tagsProvider.notifier).renameTag(tag.id, newName);
            } finally {
              if (mounted) setState(() => _busy = false);
            }
          },
        ),
      ),
    );
  }

  Future<void> _confirmAndDeleteTag(Tag tag) async {
    final l10n = AppLocalizations.of(context)!;
    if (tag.recordingCount > 0) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => DialogShortcuts(
          child: AlertDialog(
            title: Text(l10n.deleteTag),
            content: Text(l10n.deleteTagConfirmMessage(tag.name, tag.recordingCount)),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(false),
                child: Text(l10n.cancel),
              ),
              FilledButton(
                onPressed: () => Navigator.of(dialogContext).pop(true),
                child: Text(l10n.delete),
              ),
            ],
          ),
        ),
      );
      if (confirmed != true || !mounted) return;
    }

    setState(() => _busy = true);
    try {
      await ref.read(tagsProvider.notifier).deleteTag(tag.id);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(l10n.tagMutationFailed('$e'))),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _confirmAndDeleteSelected(List<Tag> allTags) async {
    final l10n = AppLocalizations.of(context)!;
    final selectedTags = allTags.where((t) => _selectedIds.contains(t.id)).toList();
    if (selectedTags.isEmpty) return;

    final totalLinks = selectedTags.fold<int>(0, (sum, t) => sum + t.recordingCount);
    if (totalLinks > 0) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => DialogShortcuts(
          child: AlertDialog(
            title: Text(l10n.deleteTag),
            content: Text(l10n.deleteTagsBatchConfirmMessage(selectedTags.length, totalLinks)),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(false),
                child: Text(l10n.cancel),
              ),
              FilledButton(
                onPressed: () => Navigator.of(dialogContext).pop(true),
                child: Text(l10n.delete),
              ),
            ],
          ),
        ),
      );
      if (confirmed != true || !mounted) return;
    }

    setState(() => _busy = true);
    try {
      await ref.read(tagsProvider.notifier).deleteTagsBatch([for (final t in selectedTags) t.id]);
      if (!mounted) return;
      setState(() {
        _selectionMode = false;
        _selectedIds.clear();
      });
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(l10n.tagMutationFailed('$e'))),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final tagsAsync = ref.watch(tagsProvider);
    final tagsState = tagsAsync.value ?? const TagsState();
    final canMutate = tagsState.supported && !tagsState.isOffline && !_busy;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(16.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (!tagsState.supported)
            Card(
              child: ListTile(
                leading: const Icon(Icons.info_outline),
                title: Text(l10n.tagsUnsupportedNotice),
              ),
            )
          else if (tagsState.isOffline)
            Card(
              child: ListTile(
                leading: const Icon(Icons.cloud_off),
                title: Text(l10n.tagsOfflineNotice),
              ),
            ),
          if (!tagsState.supported || tagsState.isOffline) const SizedBox(height: 12),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: TextField(
                  controller: _addController,
                  enabled: canMutate,
                  minLines: 1,
                  maxLines: 3,
                  textInputAction: TextInputAction.done,
                  decoration: InputDecoration(
                    hintText: l10n.addTagsHint,
                    errorText: _addErrorText,
                  ),
                  onChanged: (_) {
                    if (_addErrorText != null) {
                      setState(() => _addErrorText = null);
                    }
                  },
                  onSubmitted: canMutate ? (_) => _submitAddTags() : null,
                ),
              ),
              const SizedBox(width: 8),
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: FilledButton(
                  onPressed: canMutate ? _submitAddTags : null,
                  child: Text(l10n.addButton),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                icon: const Icon(Icons.playlist_add),
                label: Text(l10n.addStarterSet),
                onPressed: canMutate ? _showStarterSetDialog : null,
              ),
              if (!_selectionMode && tagsState.tags.isNotEmpty)
                TextButton.icon(
                  icon: const Icon(Icons.checklist),
                  label: Text(l10n.selectTags),
                  onPressed: canMutate
                      ? () => setState(() {
                            _selectionMode = true;
                            _selectedIds.clear();
                          })
                      : null,
                ),
              if (_selectionMode) ...[
                FilledButton.tonal(
                  onPressed: canMutate && _selectedIds.isNotEmpty
                      ? () => _confirmAndDeleteSelected(tagsState.tags)
                      : null,
                  child: Text(l10n.deleteSelectedTags(_selectedIds.length)),
                ),
                TextButton(
                  onPressed: () => setState(() {
                    _selectionMode = false;
                    _selectedIds.clear();
                  }),
                  child: Text(l10n.cancel),
                ),
              ],
            ],
          ),
          if (_busy || tagsAsync.isLoading)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 8),
              child: LinearProgressIndicator(),
            ),
          const SizedBox(height: 8),
          if (tagsState.tags.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: Text(l10n.noTagsYet),
            )
          else
            ListView.separated(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: tagsState.tags.length,
              separatorBuilder: (_, _) => const Divider(height: 1),
              itemBuilder: (context, index) {
                final tag = tagsState.tags[index];
                if (_selectionMode) {
                  return CheckboxListTile(
                    value: _selectedIds.contains(tag.id),
                    title: Text(tag.name),
                    subtitle: Text(l10n.tagRecordingsCount(tag.recordingCount)),
                    onChanged: canMutate
                        ? (checked) {
                            setState(() {
                              if (checked == true) {
                                _selectedIds.add(tag.id);
                              } else {
                                _selectedIds.remove(tag.id);
                              }
                            });
                          }
                        : null,
                  );
                }
                return ListTile(
                  leading: const Icon(Icons.label_outline),
                  title: Text(tag.name),
                  subtitle: Text(l10n.tagRecordingsCount(tag.recordingCount)),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        icon: const Icon(Icons.edit_outlined),
                        tooltip: l10n.renameTag,
                        onPressed: canMutate ? () => _showRenameDialog(tag) : null,
                      ),
                      IconButton(
                        icon: const Icon(Icons.delete_outline),
                        tooltip: l10n.deleteTag,
                        onPressed: canMutate ? () => _confirmAndDeleteTag(tag) : null,
                      ),
                    ],
                  ),
                );
              },
            ),
        ],
      ),
    );
  }
}

class _RenameTagDialog extends StatefulWidget {
  const _RenameTagDialog({
    required this.initialName,
    required this.onRename,
  });

  final String initialName;
  final Future<Tag> Function(String newName) onRename;

  @override
  State<_RenameTagDialog> createState() => _RenameTagDialogState();
}

class _RenameTagDialogState extends State<_RenameTagDialog> {
  late final TextEditingController _controller;
  String? _errorText;
  bool _submitting = false;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialName);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_submitting) return;
    final l10n = AppLocalizations.of(context)!;
    final err = TagNameValidator.validate(_controller.text);
    if (err != null) {
      setState(() => _errorText = localizeTagValidationError(l10n, err));
      return;
    }
    setState(() {
      _submitting = true;
      _errorText = null;
    });
    try {
      await widget.onRename(_controller.text);
      if (mounted) {
        Navigator.of(context).pop();
      }
    } on HttpStatusError catch (e) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _errorText = e.isConflict
            ? l10n.tagErrorDuplicate
            : l10n.tagMutationFailed('$e');
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _errorText = l10n.tagMutationFailed('$e');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return AlertDialog(
      title: Text(l10n.renameTag),
      content: TextField(
        controller: _controller,
        autofocus: true,
        enabled: !_submitting,
        decoration: InputDecoration(
          hintText: l10n.tagNameHint,
          errorText: _errorText,
        ),
        onChanged: (_) {
          if (_errorText != null) {
            setState(() => _errorText = null);
          }
        },
        onSubmitted: (_) => _submit(),
      ),
      actions: [
        TextButton(
          onPressed: _submitting ? null : () => Navigator.of(context).pop(),
          child: Text(l10n.cancel),
        ),
        FilledButton(
          onPressed: _submitting ? null : _submit,
          child: Text(l10n.save),
        ),
      ],
    );
  }
}
