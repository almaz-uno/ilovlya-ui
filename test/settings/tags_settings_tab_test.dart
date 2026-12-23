import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ilovlya/src/api/api_riverpod.dart';
import 'package:ilovlya/src/api/directories_riverpod.dart';
import 'package:ilovlya/src/api/exceptions.dart';
import 'package:ilovlya/src/api/housekeeper_riverpod.dart';
import 'package:ilovlya/src/api/tags_riverpod.dart';
import 'package:ilovlya/src/localization/app_localizations.dart';
import 'package:ilovlya/src/model/settings.dart';
import 'package:ilovlya/src/model/tag.dart';
import 'package:ilovlya/src/model/tenant.dart';
import 'package:ilovlya/src/settings/app_version_provider.dart';
import 'package:ilovlya/src/settings/settings_provider.dart';
import 'package:ilovlya/src/settings/settings_view.dart';
import 'package:ilovlya/src/utils/provider_retry.dart';

class _TestSettings extends SettingsNotifier {
  @override
  Future<Settings> build() async => Settings(token: 'tok', serverUrl: 'https://server.test');

  @override
  Future<void> save() async {}
}

class _TestHousekeeper extends LocalMediaHousekeeper {
  @override
  Future<(int, int)> build() async => (0, 0);
}

class _TestLocalData extends LocalDataNotifier {
  @override
  Future<int> build() async => 0;
}

class _SpyTagsNotifier extends TagsNotifier {
  _SpyTagsNotifier(
    this._initial, {
    this.onCreateTag,
    this.onCreateTagsBatch,
    this.onRenameTag,
    this.onDeleteTag,
    this.onDeleteTagsBatch,
  });

  final TagsState _initial;
  final Future<Tag> Function(String name)? onCreateTag;
  final Future<List<Tag>> Function(List<String> names)? onCreateTagsBatch;
  final Future<Tag> Function(String id, String name)? onRenameTag;
  final Future<void> Function(String id)? onDeleteTag;
  final Future<List<String>> Function(List<String> ids)? onDeleteTagsBatch;

  @override
  Future<TagsState> build() async => _initial;

  @override
  Future<void> refreshFromServer() async {}

  @override
  Future<Tag> createTag(String rawName) async {
    if (onCreateTag != null) return onCreateTag!(rawName);
    return Tag(id: 'new', name: rawName, recordingCount: 0);
  }

  @override
  Future<List<Tag>> createTagsBatch(List<String> rawNames) async {
    if (onCreateTagsBatch != null) return onCreateTagsBatch!(rawNames);
    return [for (final n in rawNames) Tag(id: n, name: n, recordingCount: 0)];
  }

  @override
  Future<Tag> renameTag(String id, String rawName) async {
    if (onRenameTag != null) return onRenameTag!(id, rawName);
    return Tag(id: id, name: rawName, recordingCount: 0);
  }

  @override
  Future<void> deleteTag(String id) async {
    await onDeleteTag?.call(id);
  }

  @override
  Future<List<String>> deleteTagsBatch(List<String> ids) async {
    if (onDeleteTagsBatch != null) return onDeleteTagsBatch!(ids);
    return ids;
  }
}

Widget _settingsMaterialApp({Locale locale = const Locale('en')}) =>
    MaterialApp(
      locale: locale,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: const SettingsView(),
    );

void main() {
  testWidgets('SettingsView exposes 4th tab Tags with recording counts, EN starter set checkboxes, 409 rename error, and delete confirmations (AC-11)', (tester) async {
    List<String>? batchCreated;
    String? createdSingle;
    String? deletedSingle;
    List<String>? deletedBatch;

    final tagsNotifier = _SpyTagsNotifier(
      const TagsState(
        supported: true,
        tags: [
          Tag(id: 't1', name: 'EmptyTag', recordingCount: 0),
          Tag(id: 't2', name: 'News', recordingCount: 3),
          Tag(id: 't3', name: 'Music', recordingCount: 2),
        ],
      ),
      onCreateTag: (name) async {
        if (name.toLowerCase() == 'news') {
          throw HttpStatusError(statusCode: 409, message: 'conflict');
        }
        createdSingle = name;
        return Tag(id: 't-new', name: name, recordingCount: 0);
      },
      onCreateTagsBatch: (names) async {
        batchCreated = names;
        return const [];
      },
      onRenameTag: (id, name) async {
        throw HttpStatusError(statusCode: 409, message: 'conflict');
      },
      onDeleteTag: (id) async {
        deletedSingle = id;
      },
      onDeleteTagsBatch: (ids) async {
        deletedBatch = ids;
        return ids;
      },
    );

    await tester.pumpWidget(
      ProviderScope(
        retry: disableProviderRetry,
        overrides: [
          settingsProvider.overrideWith(_TestSettings.new),
          tagsProvider.overrideWith(() => tagsNotifier),
          getTenantProvider.overrideWith((ref) async => Tenant(id: 't', telegramId: 1)),
          appVersionProvider.overrideWith((ref) async => '3.15.0'),
          localMediaHousekeeperProvider.overrideWith(_TestHousekeeper.new),
          localDataProvider.overrideWith(_TestLocalData.new),
          storePlacesProvider.overrideWith((ref) async => StorePlaces(dataDir: '', mediaDir: '')),
          mediaDirsProvider.overrideWith((ref) async => const []),
        ],
        child: _settingsMaterialApp(locale: const Locale('en')),
      ),
    );
    await tester.pumpAndSettle();

    // 4th tab "Tags" with Icons.label is present.
    expect(find.byType(Tab), findsNWidgets(4));
    expect(find.byIcon(Icons.label), findsOneWidget);
    await tester.tap(find.text('Tags'));
    await tester.pumpAndSettle();

    // Tags and their counts (including 0) are displayed.
    expect(find.text('EmptyTag'), findsOneWidget);
    expect(find.text('0 recordings'), findsOneWidget);
    expect(find.text('News'), findsOneWidget);
    expect(find.text('3 recordings'), findsOneWidget);

    // Single tag creation shows 409 duplicate inline and succeeds for a new name.
    final addField = find.byType(TextField).first;
    await tester.enterText(addField, 'News');
    await tester.tap(find.widgetWithText(FilledButton, 'Add'));
    await tester.pumpAndSettle();
    expect(find.text('A tag with this name already exists'), findsOneWidget);
    await tester.enterText(addField, 'Podcasts');
    await tester.tap(find.widgetWithText(FilledButton, 'Add'));
    await tester.pumpAndSettle();
    expect(createdSingle, 'Podcasts');

    // Newline-separated paste preserves newlines and submits batch create.
    await tester.enterText(addField, 'Alpha\nBeta');
    await tester.tap(find.widgetWithText(FilledButton, 'Add'));
    await tester.pumpAndSettle();
    expect(batchCreated, ['Alpha', 'Beta']);

    // Open EN "Add starter set", uncheck 2 items, submit -> calls batch with 4 checked names.
    await tester.tap(find.text('Add starter set'));
    await tester.pumpAndSettle();
    for (final preset in ['News', 'Films', 'Commentary', 'Entertainment', 'Audiobooks', 'Music']) {
      expect(find.widgetWithText(CheckboxListTile, preset), findsOneWidget);
    }
    await tester.tap(find.widgetWithText(CheckboxListTile, 'Commentary'));
    await tester.tap(find.widgetWithText(CheckboxListTile, 'Entertainment'));
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(of: find.byType(AlertDialog), matching: find.text('Add')));
    await tester.pumpAndSettle();
    expect(batchCreated, ['News', 'Films', 'Audiobooks', 'Music']);

    // Rename dialog surfaces 409 Conflict inline without closing the dialog.
    final newsTile = find.ancestor(of: find.text('News'), matching: find.byType(ListTile));
    await tester.tap(find.descendant(of: newsTile, matching: find.byTooltip('Rename tag')));
    await tester.pumpAndSettle();
    await tester.enterText(find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField)), 'Music');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget, reason: '409 must keep dialog open');
    expect(find.text('A tag with this name already exists'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    // Deleting tag with recordingCount > 0 requires confirmation naming tag and count.
    await tester.tap(find.descendant(of: newsTile, matching: find.byTooltip('Delete tag')));
    await tester.pumpAndSettle();
    expect(find.textContaining('News'), findsWidgets);
    expect(find.textContaining('3 recordings'), findsWidgets);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(deletedSingle, isNull);

    await tester.tap(find.descendant(of: newsTile, matching: find.byTooltip('Delete tag')));
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(of: find.byType(AlertDialog), matching: find.text('Delete')));
    await tester.pumpAndSettle();
    expect(deletedSingle, 't2');

    // Multi-select batch delete with recordingCount > 0 requires confirmation.
    await tester.tap(find.text('Select'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(CheckboxListTile, 'News'));
    await tester.tap(find.widgetWithText(CheckboxListTile, 'Music'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete selected (2)'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.textContaining('5 recording links'), findsOneWidget);
    await tester.tap(find.descendant(of: find.byType(AlertDialog), matching: find.text('Delete')));
    await tester.pumpAndSettle();
    expect(deletedBatch, unorderedEquals(['t2', 't3']));
  });

  testWidgets('Russian locale starter set shows the 6 Russian tags (AC-11)', (tester) async {
    List<String>? batchCreated;
    final tagsNotifier = _SpyTagsNotifier(
      const TagsState(supported: true, tags: []),
      onCreateTagsBatch: (names) async {
        batchCreated = names;
        return const [];
      },
    );

    await tester.pumpWidget(
      ProviderScope(
        retry: disableProviderRetry,
        overrides: [
          settingsProvider.overrideWith(_TestSettings.new),
          tagsProvider.overrideWith(() => tagsNotifier),
          getTenantProvider.overrideWith((ref) async => Tenant(id: 't', telegramId: 1)),
          appVersionProvider.overrideWith((ref) async => '3.15.0'),
          localMediaHousekeeperProvider.overrideWith(_TestHousekeeper.new),
          localDataProvider.overrideWith(_TestLocalData.new),
          storePlacesProvider.overrideWith((ref) async => StorePlaces(dataDir: '', mediaDir: '')),
          mediaDirsProvider.overrideWith((ref) async => const []),
        ],
        child: _settingsMaterialApp(locale: const Locale('ru')),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Теги'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Добавить базовый набор'));
    await tester.pumpAndSettle();

    const ruPresets = ['новости', 'кино', 'публицистика', 'развлечения', 'аудиокниги', 'музыка'];
    for (final preset in ruPresets) {
      expect(find.widgetWithText(CheckboxListTile, preset), findsOneWidget);
    }

    await tester.tap(find.widgetWithText(CheckboxListTile, 'развлечения'));
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(of: find.byType(AlertDialog), matching: find.text('Добавить')));
    await tester.pumpAndSettle();
    expect(batchCreated, ['новости', 'кино', 'публицистика', 'аудиокниги', 'музыка']);
  });

  testWidgets('disables mutations and shows notice when unsupported (404) or offline (AC-12)', (tester) async {
    final unsupportedNotifier = _SpyTagsNotifier(
      const TagsState(supported: false, tags: [Tag(id: 't1', name: 'Cached', recordingCount: 1)]),
    );

    await tester.pumpWidget(
      ProviderScope(
        retry: disableProviderRetry,
        overrides: [
          settingsProvider.overrideWith(_TestSettings.new),
          tagsProvider.overrideWith(() => unsupportedNotifier),
          getTenantProvider.overrideWith((ref) async => Tenant(id: 't', telegramId: 1)),
          appVersionProvider.overrideWith((ref) async => '3.15.0'),
          localMediaHousekeeperProvider.overrideWith(_TestHousekeeper.new),
          localDataProvider.overrideWith(_TestLocalData.new),
          storePlacesProvider.overrideWith((ref) async => StorePlaces(dataDir: '', mediaDir: '')),
          mediaDirsProvider.overrideWith((ref) async => const []),
        ],
        child: _settingsMaterialApp(),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Tags'));
    await tester.pumpAndSettle();

    expect(find.text('Tags are not supported by this server version'), findsOneWidget);
    final addButton = tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Add'));
    expect(addButton.onPressed, isNull);
  });
}
