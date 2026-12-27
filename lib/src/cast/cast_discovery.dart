import 'cast_discovery_stub.dart' if (dart.library.io) 'cast_discovery_io.dart' as impl;
import 'cast_models.dart';

/// Snapshot emitted by [CastDiscoverySource] while the Cast picker is open.
class CastDiscoverySnapshot {
  const CastDiscoverySnapshot({
    this.devices = const [],
    this.isScanning = false,
    this.error,
  });

  final List<ChromecastDevice> devices;
  final bool isScanning;
  final Object? error;
}

/// Abstract LAN Cast receiver discovery stream (`_googlecast._tcp`).
abstract class CastDiscoverySource {
  /// Starts browsing when listened to and stops when the subscription cancels.
  Stream<CastDiscoverySnapshot> discover();
}

/// Creates the platform-specific [CastDiscoverySource].
CastDiscoverySource createCastDiscoverySource() => impl.createCastDiscoverySource();
