import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:ilovlya/src/cast/cast_discovery.dart';
import 'package:ilovlya/src/cast/cast_models.dart';
import 'package:ilovlya/src/cast/cast_picker_view.dart';
import 'package:ilovlya/src/cast/cast_providers.dart';
import 'package:ilovlya/src/localization/app_localizations.dart';
import 'package:ilovlya/src/tv/tv_api.dart';
import 'package:ilovlya/src/tv/tv_models.dart';
import 'package:ilovlya/src/utils/provider_retry.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _StaticDiscovery implements CastDiscoverySource {
  _StaticDiscovery(this.snapshot);
  final CastDiscoverySnapshot snapshot;

  @override
  Stream<CastDiscoverySnapshot> discover() => Stream<CastDiscoverySnapshot>.value(snapshot);
}

class _ActiveSessionNotifier extends ChromecastSession {
  _ActiveSessionNotifier(this._initial);
  final ChromecastSessionState _initial;

  @override
  ChromecastSessionState build() => _initial;
}

Widget _wrap(Widget child, {required List<Override> overrides}) {
  return ProviderScope(
    retry: disableProviderRetry,
    overrides: overrides,
    child: MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      locale: const Locale('en'),
      home: Scaffold(body: child),
    ),
  );
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('CastPickerView (AC-3, AC-4)', () {
    testWidgets('shows active Chromecast banner, discovered Chromecasts, live Browser TV sessions, and discovery error notice', (tester) async {
      const gostinaya = ChromecastDevice(
        id: 'id-1',
        name: 'Гостиная',
        model: 'Chromecast',
        host: '192.168.50.127',
        port: 8009,
        isDiscovered: true,
      );
      final tvSession = TvSession(
        id: 'abcdef123456',
        connected: true,
        phase: TvPhase.paired,
        position: 0,
        duration: 0,
      );

      await tester.pumpWidget(
        _wrap(
          const CastPickerView(recordingId: 'rec-2'),
          overrides: [
            castDiscoverySourceProvider.overrideWithValue(
              _StaticDiscovery(
                const CastDiscoverySnapshot(
                  devices: [gostinaya],
                  isScanning: false,
                  error: 'Avahi unavailable',
                ),
              ),
            ),
            tvSessionsProvider.overrideWith((ref) async => [tvSession]),
            chromecastSessionProvider.overrideWith(
              () => _ActiveSessionNotifier(
                const ChromecastSessionState(
                  device: gostinaya,
                  recordingId: null, // idle after Stop casting
                  phase: CastPlaybackPhase.idle,
                  isConnected: true,
                ),
              ),
            ),
          ],
        ),
      );
      await tester.pumpAndSettle();

      // Active Chromecast banner shown even when idle after Stop casting.
      expect(find.byKey(const ValueKey('cast_active_device_banner')), findsOneWidget);
      expect(find.byKey(const ValueKey('cast_here_button')), findsOneWidget);
      expect(find.byKey(const ValueKey('cast_disconnect_banner_button')), findsOneWidget);

      // Non-blocking discovery error notice shown while devices & Browser TV remain usable.
      expect(find.textContaining('Automatic device discovery is unavailable'), findsOneWidget);
      expect(find.text('Гостиная'), findsOneWidget);
      expect(find.byKey(const ValueKey('cast_browser_tv_abcdef123456')), findsOneWidget);
      expect(find.byKey(const ValueKey('cast_add_by_ip_button')), findsOneWidget);
      expect(find.byKey(const ValueKey('cast_pair_browser_tv_button')), findsOneWidget);
    });

    testWidgets('Add Chromecast by IP validates input, persists endpoint, and immediately returns CastPickerChromecast', (tester) async {
      CastPickerChoice? result;

      await tester.pumpWidget(
        _wrap(
          Builder(
            builder: (context) => ElevatedButton(
              onPressed: () async {
                result = await CastPickerView.show(context, recordingId: 'rec-1');
              },
              child: const Text('Open'),
            ),
          ),
          overrides: [
            castDiscoverySourceProvider.overrideWithValue(_StaticDiscovery(const CastDiscoverySnapshot())),
            tvSessionsProvider.overrideWith((ref) async => const []),
          ],
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('cast_add_by_ip_button')));
      await tester.pumpAndSettle();

      // Invalid host shows validation error without closing dialog.
      await tester.enterText(find.byKey(const ValueKey('cast_manual_host_field')), 'http://bad');
      await tester.tap(find.byKey(const ValueKey('cast_manual_submit_button')));
      await tester.pumpAndSettle();
      expect(find.text('Enter a valid IP address or hostname'), findsOneWidget);

      // Valid IP + name closes dialog & picker and immediately returns CastPickerChromecast.
      await tester.enterText(find.byKey(const ValueKey('cast_manual_host_field')), '192.168.50.127');
      await tester.enterText(find.byKey(const ValueKey('cast_manual_name_field')), 'Гостиная');
      await tester.tap(find.byKey(const ValueKey('cast_manual_submit_button')));
      await tester.pumpAndSettle();

      expect(result, isA<CastPickerChromecast>());
      final picked = (result! as CastPickerChromecast).device;
      expect(picked.host, '192.168.50.127');
      expect(picked.port, 8009);
      expect(picked.name, 'Гостиная');
    });
  });
}
