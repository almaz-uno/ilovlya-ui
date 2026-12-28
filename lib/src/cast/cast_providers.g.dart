// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'cast_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Whether direct Chromecast casting is supported on this platform (overridable in tests).

@ProviderFor(castSupported)
final castSupportedProvider = CastSupportedProvider._();

/// Whether direct Chromecast casting is supported on this platform (overridable in tests).

final class CastSupportedProvider extends $FunctionalProvider<bool, bool, bool>
    with $Provider<bool> {
  /// Whether direct Chromecast casting is supported on this platform (overridable in tests).
  CastSupportedProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'castSupportedProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$castSupportedHash();

  @$internal
  @override
  $ProviderElement<bool> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  bool create(Ref ref) {
    return castSupported(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }
}

String _$castSupportedHash() => r'10ee7f9e8f8116f82e8e67bafc978ede7ae6188a';

/// Platform transport connector (overridable in unit/widget tests).

@ProviderFor(castTransportConnector)
final castTransportConnectorProvider = CastTransportConnectorProvider._();

/// Platform transport connector (overridable in unit/widget tests).

final class CastTransportConnectorProvider
    extends
        $FunctionalProvider<
          CastTransportConnector,
          CastTransportConnector,
          CastTransportConnector
        >
    with $Provider<CastTransportConnector> {
  /// Platform transport connector (overridable in unit/widget tests).
  CastTransportConnectorProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'castTransportConnectorProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$castTransportConnectorHash();

  @$internal
  @override
  $ProviderElement<CastTransportConnector> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  CastTransportConnector create(Ref ref) {
    return castTransportConnector(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(CastTransportConnector value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<CastTransportConnector>(value),
    );
  }
}

String _$castTransportConnectorHash() =>
    r'653ce252164d55dfdda69d1114b35aff68b25f5e';

/// Platform mDNS discovery source (overridable in unit/widget tests).

@ProviderFor(castDiscoverySource)
final castDiscoverySourceProvider = CastDiscoverySourceProvider._();

/// Platform mDNS discovery source (overridable in unit/widget tests).

final class CastDiscoverySourceProvider
    extends
        $FunctionalProvider<
          CastDiscoverySource,
          CastDiscoverySource,
          CastDiscoverySource
        >
    with $Provider<CastDiscoverySource> {
  /// Platform mDNS discovery source (overridable in unit/widget tests).
  CastDiscoverySourceProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'castDiscoverySourceProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$castDiscoverySourceHash();

  @$internal
  @override
  $ProviderElement<CastDiscoverySource> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  CastDiscoverySource create(Ref ref) {
    return castDiscoverySource(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(CastDiscoverySource value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<CastDiscoverySource>(value),
    );
  }
}

String _$castDiscoverySourceHash() =>
    r'fb3e21e0faa322df09f6ef73229d6aa3a1d60bc0';

/// Persistent store for manually added Chromecast endpoints.

@ProviderFor(manualChromecastDevicesStore)
final manualChromecastDevicesStoreProvider =
    ManualChromecastDevicesStoreProvider._();

/// Persistent store for manually added Chromecast endpoints.

final class ManualChromecastDevicesStoreProvider
    extends
        $FunctionalProvider<
          ManualChromecastDevicesStore,
          ManualChromecastDevicesStore,
          ManualChromecastDevicesStore
        >
    with $Provider<ManualChromecastDevicesStore> {
  /// Persistent store for manually added Chromecast endpoints.
  ManualChromecastDevicesStoreProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'manualChromecastDevicesStoreProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$manualChromecastDevicesStoreHash();

  @$internal
  @override
  $ProviderElement<ManualChromecastDevicesStore> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  ManualChromecastDevicesStore create(Ref ref) {
    return manualChromecastDevicesStore(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(ManualChromecastDevicesStore value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<ManualChromecastDevicesStore>(value),
    );
  }
}

String _$manualChromecastDevicesStoreHash() =>
    r'8993e3d34136d68d4490ca414fd78878817e4a5b';

/// Clock function used for playback interpolation and timestamps (overridable in tests).

@ProviderFor(castClock)
final castClockProvider = CastClockProvider._();

/// Clock function used for playback interpolation and timestamps (overridable in tests).

final class CastClockProvider
    extends
        $FunctionalProvider<
          DateTime Function(),
          DateTime Function(),
          DateTime Function()
        >
    with $Provider<DateTime Function()> {
  /// Clock function used for playback interpolation and timestamps (overridable in tests).
  CastClockProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'castClockProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$castClockHash();

  @$internal
  @override
  $ProviderElement<DateTime Function()> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  DateTime Function() create(Ref ref) {
    return castClock(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(DateTime Function() value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<DateTime Function()>(value),
    );
  }
}

String _$castClockHash() => r'ca057dad2a88e3ae8031f3ac52398e2c1d125a66';

/// Polling period for `MEDIA_STATUS` while playing (overridable in tests).

@ProviderFor(castPollInterval)
final castPollIntervalProvider = CastPollIntervalProvider._();

/// Polling period for `MEDIA_STATUS` while playing (overridable in tests).

final class CastPollIntervalProvider
    extends $FunctionalProvider<Duration, Duration, Duration>
    with $Provider<Duration> {
  /// Polling period for `MEDIA_STATUS` while playing (overridable in tests).
  CastPollIntervalProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'castPollIntervalProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$castPollIntervalHash();

  @$internal
  @override
  $ProviderElement<Duration> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  Duration create(Ref ref) {
    return castPollInterval(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(Duration value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<Duration>(value),
    );
  }
}

String _$castPollIntervalHash() => r'd70ebf4b2c8b10e2b50ad2939ac5b5713ad7368a';

/// Managed list of user-entered Chromecast endpoints stored in `SharedPreferences`.

@ProviderFor(ManualChromecastDevices)
final manualChromecastDevicesProvider = ManualChromecastDevicesProvider._();

/// Managed list of user-entered Chromecast endpoints stored in `SharedPreferences`.
final class ManualChromecastDevicesProvider
    extends
        $AsyncNotifierProvider<
          ManualChromecastDevices,
          List<ManualChromecastEndpoint>
        > {
  /// Managed list of user-entered Chromecast endpoints stored in `SharedPreferences`.
  ManualChromecastDevicesProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'manualChromecastDevicesProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$manualChromecastDevicesHash();

  @$internal
  @override
  ManualChromecastDevices create() => ManualChromecastDevices();
}

String _$manualChromecastDevicesHash() =>
    r'48444c8c370d334051a4505593be4c5887847e09';

/// Managed list of user-entered Chromecast endpoints stored in `SharedPreferences`.

abstract class _$ManualChromecastDevices
    extends $AsyncNotifier<List<ManualChromecastEndpoint>> {
  FutureOr<List<ManualChromecastEndpoint>> build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref =
        this.ref
            as $Ref<
              AsyncValue<List<ManualChromecastEndpoint>>,
              List<ManualChromecastEndpoint>
            >;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<
                AsyncValue<List<ManualChromecastEndpoint>>,
                List<ManualChromecastEndpoint>
              >,
              AsyncValue<List<ManualChromecastEndpoint>>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// Pure auto-dispose mDNS discovery stream.
///
/// Kept independent of [manualChromecastDevicesProvider] so adding or deleting a manual
/// endpoint never restarts the underlying mDNS browser.

@ProviderFor(chromecastDiscovery)
final chromecastDiscoveryProvider = ChromecastDiscoveryProvider._();

/// Pure auto-dispose mDNS discovery stream.
///
/// Kept independent of [manualChromecastDevicesProvider] so adding or deleting a manual
/// endpoint never restarts the underlying mDNS browser.

final class ChromecastDiscoveryProvider
    extends
        $FunctionalProvider<
          AsyncValue<CastDiscoverySnapshot>,
          CastDiscoverySnapshot,
          Stream<CastDiscoverySnapshot>
        >
    with
        $FutureModifier<CastDiscoverySnapshot>,
        $StreamProvider<CastDiscoverySnapshot> {
  /// Pure auto-dispose mDNS discovery stream.
  ///
  /// Kept independent of [manualChromecastDevicesProvider] so adding or deleting a manual
  /// endpoint never restarts the underlying mDNS browser.
  ChromecastDiscoveryProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'chromecastDiscoveryProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$chromecastDiscoveryHash();

  @$internal
  @override
  $StreamProviderElement<CastDiscoverySnapshot> $createElement(
    $ProviderPointer pointer,
  ) => $StreamProviderElement(pointer);

  @override
  Stream<CastDiscoverySnapshot> create(Ref ref) {
    return chromecastDiscovery(ref);
  }
}

String _$chromecastDiscoveryHash() =>
    r'56a485abc670d88a4335c541e835825a407c281f';

/// Derived view merging live mDNS discoveries with manually saved endpoints.
///
/// Deduplicates by `id` / normalized endpoint key (`host:port` or `[ipv6]:port`). When a
/// manual endpoint matches a discovered device's endpoint key, it is merged onto the
/// discovered entry (`isManual: true`) rather than listed twice.

@ProviderFor(chromecastDevices)
final chromecastDevicesProvider = ChromecastDevicesProvider._();

/// Derived view merging live mDNS discoveries with manually saved endpoints.
///
/// Deduplicates by `id` / normalized endpoint key (`host:port` or `[ipv6]:port`). When a
/// manual endpoint matches a discovered device's endpoint key, it is merged onto the
/// discovered entry (`isManual: true`) rather than listed twice.

final class ChromecastDevicesProvider
    extends
        $FunctionalProvider<
          ChromecastDevicesView,
          ChromecastDevicesView,
          ChromecastDevicesView
        >
    with $Provider<ChromecastDevicesView> {
  /// Derived view merging live mDNS discoveries with manually saved endpoints.
  ///
  /// Deduplicates by `id` / normalized endpoint key (`host:port` or `[ipv6]:port`). When a
  /// manual endpoint matches a discovered device's endpoint key, it is merged onto the
  /// discovered entry (`isManual: true`) rather than listed twice.
  ChromecastDevicesProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'chromecastDevicesProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$chromecastDevicesHash();

  @$internal
  @override
  $ProviderElement<ChromecastDevicesView> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  ChromecastDevicesView create(Ref ref) {
    return chromecastDevices(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(ChromecastDevicesView value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<ChromecastDevicesView>(value),
    );
  }
}

String _$chromecastDevicesHash() => r'4cce9c2076929c7262fa23c79ae3116a4e7d1773';

/// Global Chromecast session controller surviving navigation across screens.

@ProviderFor(ChromecastSession)
final chromecastSessionProvider = ChromecastSessionProvider._();

/// Global Chromecast session controller surviving navigation across screens.
final class ChromecastSessionProvider
    extends $NotifierProvider<ChromecastSession, ChromecastSessionState> {
  /// Global Chromecast session controller surviving navigation across screens.
  ChromecastSessionProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'chromecastSessionProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$chromecastSessionHash();

  @$internal
  @override
  ChromecastSession create() => ChromecastSession();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(ChromecastSessionState value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<ChromecastSessionState>(value),
    );
  }
}

String _$chromecastSessionHash() => r'90b3bd35d9385cf4c61cf24fdda7a32f0a4cc3d9';

/// Global Chromecast session controller surviving navigation across screens.

abstract class _$ChromecastSession extends $Notifier<ChromecastSessionState> {
  ChromecastSessionState build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref =
        this.ref as $Ref<ChromecastSessionState, ChromecastSessionState>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<ChromecastSessionState, ChromecastSessionState>,
              ChromecastSessionState,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
