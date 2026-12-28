import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ilovlya/src/api/api_riverpod.dart';
import 'package:ilovlya/src/api/local_download_task_riverpod.dart';
import 'package:ilovlya/src/api/media_list_riverpod.dart';
import 'package:ilovlya/src/api/tags_riverpod.dart';
import 'package:ilovlya/src/api/thumbnail_riverpod.dart';
import 'package:ilovlya/src/localization/app_localizations.dart';
import 'package:ilovlya/src/media/media_filter_bar.dart';
import 'package:ilovlya/src/media/media_list.dart';
import 'package:ilovlya/src/model/local_download.dart';
import 'package:ilovlya/src/model/recording_info.dart';
import 'package:ilovlya/src/model/settings.dart';
import 'package:ilovlya/src/model/tag.dart';
import 'package:ilovlya/src/model/tenant.dart';
import 'package:ilovlya/src/settings/settings_provider.dart';
import 'package:ilovlya/src/utils/provider_retry.dart';

const _png = <int>[
  0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 0x00, 0x00, 0x00, 0x0d,
  0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1f, 0x15, 0xc4, 0x89, 0x00, 0x00, 0x00,
  0x0b, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9c, 0x63, 0x60, 0x00, 0x02, 0x00,
  0x00, 0x05, 0x00, 0x01, 0xa5, 0xf6, 0x45, 0x40, 0x00, 0x00, 0x00, 0x00,
  0x49, 0x45, 0x4e, 0x44, 0xae, 0x42, 0x60, 0x82,
];

class _Settings extends SettingsNotifier {
  _Settings([this._initial]);
  final Settings? _initial;

  @override
  Future<Settings> build() async => _initial ?? Settings();

  @override
  Future<void> save() async {}
}

class _LocalDT extends LocalDTNotifier {
  @override
  Map<String, LocalDownloadTask> build() => {};
}

class _Thumb extends ThumbnailDataNotifier {
  @override
  Future<Uint8List> build(String thumbnailUrl) async => Uint8List.fromList(_png);
}

class _RawList extends RawMediaListNotifier {
  _RawList(this._recordings);
  final List<RecordingInfo> _recordings;

  @override
  Future<List<RecordingInfo>> build() async => _recordings;

  @override
  Future<void> refreshFromServer({bool force = false}) async {}
}

class _Tags extends TagsNotifier {
  _Tags(this._state);
  final TagsState _state;

  @override
  Future<TagsState> build() async => _state;

  @override
  Future<void> refreshFromServer() async {}
}

void main() {
  setUp(() {
    mediaListPlayerPlaying = () => false;
  });

  const mediaListApp = MaterialApp(
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: MediaListViewRiverpod(),
  );

  testWidgets('renders MediaFilterBar above RefreshIndicator, caps row tags at 3 + overflow, and resets session filters', (tester) async {
    final recordings = [
      RecordingInfo(
        id: 'r1',
        title: 'Five Tag Video',
        extractor: 'youtube',
        mediaKind: 'video',
        duration: 120,
        thumbnailUrl: 'thumb:1',
        tags: const [
          TagRef(id: 't1', name: 'Alpha'),
          TagRef(id: 't2', name: 'Beta'),
          TagRef(id: 't3', name: 'Gamma'),
          TagRef(id: 't4', name: 'Delta'),
          TagRef(id: 't5', name: 'Epsilon'),
        ],
      ),
      RecordingInfo(
        id: 'r2',
        title: 'Audio Podcast',
        extractor: 'telegram',
        mediaKind: 'audio',
        duration: 60,
        thumbnailUrl: 'thumb:2',
        tags: const [],
      ),
    ];

    await tester.pumpWidget(
      ProviderScope(
        retry: disableProviderRetry,
        overrides: [
          settingsProvider.overrideWith(() => _Settings(null)),
          localDTProvider.overrideWith(_LocalDT.new),
          rawMediaListProvider.overrideWith(() => _RawList(recordings)),
          tagsProvider.overrideWith(
            () => _Tags(
              const TagsState(
                supported: true,
                tags: [
                  Tag(id: 't1', name: 'Alpha', recordingCount: 1),
                  Tag(id: 't2', name: 'Beta', recordingCount: 1),
                  Tag(id: 't3', name: 'Gamma', recordingCount: 1),
                  Tag(id: 't4', name: 'Delta', recordingCount: 1),
                  Tag(id: 't5', name: 'Epsilon', recordingCount: 1),
                ],
              ),
            ),
          ),
          getTenantProvider.overrideWith((ref) async => Tenant(id: 't', telegramId: 1)),
          for (final r in recordings)
            thumbnailDataProvider(r.thumbnailUrl).overrideWith(_Thumb.new),
        ],
        child: mediaListApp,
      ),
    );
    await tester.pumpAndSettle();

    // MediaFilterBar is positioned above RefreshIndicator.
    final barTop = tester.getTopLeft(find.byType(MediaFilterBar)).dy;
    final refreshTop = tester.getTopLeft(find.byType(RefreshIndicator)).dy;
    expect(barTop, lessThan(refreshTop));

    // Audio & Video chips are visible when supported and recordings carry mediaKind.
    expect(find.widgetWithText(FilterChip, 'Audio'), findsOneWidget);
    expect(find.widgetWithText(FilterChip, 'Video'), findsOneWidget);

    // Row 1 displays at most 3 tags + "+2" overflow badge.
    final firstTile = find.byType(ListTile).first;
    expect(find.descendant(of: firstTile, matching: find.text('Alpha')), findsOneWidget);
    expect(find.descendant(of: firstTile, matching: find.text('Beta')), findsOneWidget);
    expect(find.descendant(of: firstTile, matching: find.text('Gamma')), findsOneWidget);
    expect(find.descendant(of: firstTile, matching: find.text('Delta')), findsNothing);
    expect(find.descendant(of: firstTile, matching: find.text('+2')), findsOneWidget);

    // AppBar PopupMenuButton keeps only sort items (no seen/hidden/server/local toggles).
    await tester.tap(find.byTooltip('More options'));
    await tester.pumpAndSettle();
    expect(find.text('sort by created'), findsOneWidget);
    expect(find.text('sort by updated'), findsOneWidget);
    expect(find.text('show seen'), findsNothing);
    expect(find.text('show hidden'), findsNothing);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();

    // Filter to Audio + Alpha (empty intersection) -> shows Reset filters button.
    await tester.tap(find.widgetWithText(FilterChip, 'Audio'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Audio Podcast'), findsOneWidget);
    expect(find.textContaining('Five Tag Video'), findsNothing);

    // Scroll filter bar to find Alpha chip and tap it.
    await tester.ensureVisible(find.widgetWithText(FilterChip, 'Alpha'));
    await tester.tap(find.widgetWithText(FilterChip, 'Alpha'));
    await tester.pumpAndSettle();
    expect(find.text('No recordings. Check the filters.'), findsOneWidget);
    expect(find.text('Reset filters'), findsOneWidget);

    // Tap Reset filters -> both recordings return.
    await tester.tap(find.text('Reset filters'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Five Tag Video'), findsOneWidget);
    expect(find.textContaining('Audio Podcast'), findsOneWidget);
  });

  testWidgets('hides Audio and Video filter chips when server does not support tags (404)', (tester) async {
    final recordings = [
      RecordingInfo(
        id: 'r1',
        title: 'Old Server Clip',
        extractor: 'youtube',
        mediaKind: 'video',
        duration: 60,
        thumbnailUrl: 'thumb:1',
      ),
    ];

    await tester.pumpWidget(
      ProviderScope(
        retry: disableProviderRetry,
        overrides: [
          settingsProvider.overrideWith(() => _Settings(null)),
          localDTProvider.overrideWith(_LocalDT.new),
          rawMediaListProvider.overrideWith(() => _RawList(recordings)),
          tagsProvider.overrideWith(() => _Tags(const TagsState(supported: false))),
          getTenantProvider.overrideWith((ref) async => Tenant(id: 't', telegramId: 1)),
          for (final r in recordings)
            thumbnailDataProvider(r.thumbnailUrl).overrideWith(_Thumb.new),
        ],
        child: mediaListApp,
      ),
    );
    await tester.pumpAndSettle();

    expect(find.widgetWithText(FilterChip, 'Audio'), findsNothing);
    expect(find.widgetWithText(FilterChip, 'Video'), findsNothing);
    expect(find.widgetWithText(FilterChip, 'Seen'), findsOneWidget);
    expect(find.widgetWithText(FilterChip, 'Server'), findsOneWidget);
  });

  testWidgets('debounces search by 150 ms, resists Clear filters race, and disposes cleanly with pending debounce', (tester) async {
    final recordings = [
      RecordingInfo(
        id: 'r1',
        title: 'Alpha Video',
        extractor: 'youtube',
        mediaKind: 'video',
        duration: 60,
        thumbnailUrl: 'thumb:1',
      ),
      RecordingInfo(
        id: 'r2',
        title: 'Beta Audio',
        extractor: 'telegram',
        mediaKind: 'audio',
        duration: 60,
        thumbnailUrl: 'thumb:2',
      ),
    ];

    await tester.pumpWidget(
      ProviderScope(
        retry: disableProviderRetry,
        overrides: [
          settingsProvider.overrideWith(() => _Settings(null)),
          localDTProvider.overrideWith(_LocalDT.new),
          rawMediaListProvider.overrideWith(() => _RawList(recordings)),
          tagsProvider.overrideWith(() => _Tags(const TagsState(supported: true))),
          getTenantProvider.overrideWith((ref) async => Tenant(id: 't', telegramId: 1)),
          for (final r in recordings)
            thumbnailDataProvider(r.thumbnailUrl).overrideWith(_Thumb.new),
        ],
        child: mediaListApp,
      ),
    );
    await tester.pumpAndSettle();

    // Open search bar and type 'Alpha'.
    await tester.tap(find.text('Search...'));
    await tester.pumpAndSettle();
    final field = find.byType(TextFormField);
    expect(field, findsOneWidget);

    await tester.enterText(field, 'Alpha');
    // At 100 ms (< 150 ms debounce), both items are still shown.
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.textContaining('Beta Audio'), findsOneWidget);

    // After another 100 ms (> 150 ms total), debounce fires and filters to Alpha.
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump();
    expect(find.textContaining('Alpha Video'), findsOneWidget);
    expect(find.textContaining('Beta Audio'), findsNothing);

    // Clear/Reset race: scroll Clear filters into view first, then type 'Beta' and tap Clear within 50 ms (< 150 ms).
    final clearChip = find.widgetWithText(ActionChip, 'Clear filters');
    await tester.ensureVisible(clearChip);
    await tester.pump();
    await tester.enterText(field, 'Beta');
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(clearChip);
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pump();
    expect(find.textContaining('Alpha Video'), findsOneWidget);
    expect(find.textContaining('Beta Audio'), findsOneWidget);

    // Dispose cleanly while a debounce timer is pending.
    await tester.enterText(field, 'Alpha');
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 250));
  });
}
