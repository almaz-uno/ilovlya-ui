import 'cast_discovery.dart';

CastDiscoverySource createCastDiscoverySource() => const _StubCastDiscoverySource();

class _StubCastDiscoverySource implements CastDiscoverySource {
  const _StubCastDiscoverySource();

  @override
  Stream<CastDiscoverySnapshot> discover() => Stream<CastDiscoverySnapshot>.value(
        const CastDiscoverySnapshot(devices: [], isScanning: false),
      );
}
