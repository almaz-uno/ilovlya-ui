import 'dart:async';

import 'package:bonsoir/bonsoir.dart';

import '../utils/logger_provider.dart';
import 'cast_discovery.dart';
import 'cast_models.dart';

const String _googlecastServiceType = '_googlecast._tcp';

CastDiscoverySource createCastDiscoverySource() => _BonsoirCastDiscoverySource();

class _BonsoirCastDiscoverySource implements CastDiscoverySource {
  @override
  Stream<CastDiscoverySnapshot> discover() {
    late final StreamController<CastDiscoverySnapshot> controller;
    BonsoirDiscovery? discovery;
    StreamSubscription<BonsoirDiscoveryEvent>? sub;
    final byServiceName = <String, ChromecastDevice>{};
    var cancelled = false;

    void emitDevices({required bool isScanning, Object? error}) {
      if (cancelled || controller.isClosed) {
        return;
      }
      // Deduplicate resolved devices by device id or normalized endpoint key.
      final seenKeys = <String>{};
      final unique = <ChromecastDevice>[];
      for (final d in byServiceName.values) {
        final dedupKey = d.id.isNotEmpty ? 'id:${d.id}' : 'ep:${d.endpointKey}';
        if (seenKeys.add(dedupKey)) {
          unique.add(d);
        }
      }
      unique.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
      controller.add(CastDiscoverySnapshot(devices: unique, isScanning: isScanning, error: error));
    }

    Future<void> start() async {
      emitDevices(isScanning: true);
      try {
        final d = BonsoirDiscovery(type: _googlecastServiceType, printLogs: false);
        discovery = d;
        // Mandatory in bonsoir 7.x before subscribing to eventStream or calling start().
        await d.initialize();
        if (cancelled) {
          await d.stop();
          return;
        }

        sub = d.eventStream?.listen(
          (event) {
            if (cancelled) {
              return;
            }
            switch (event) {
              case BonsoirDiscoveryServiceFoundEvent(:final service):
                service.resolve(d.serviceResolver);
              case BonsoirDiscoveryServiceResolvedEvent(:final service):
              case BonsoirDiscoveryServiceUpdatedEvent(:final service):
                final device = _serviceToDevice(service);
                if (device != null) {
                  byServiceName[service.name] = device;
                  emitDevices(isScanning: true);
                }
              case BonsoirDiscoveryServiceLostEvent(:final service):
                if (byServiceName.remove(service.name) != null) {
                  emitDevices(isScanning: true);
                }
              case BonsoirDiscoveryStoppedEvent():
                emitDevices(isScanning: false);
              case BonsoirDiscoveryStartedEvent():
              case BonsoirDiscoveryServiceResolveFailedEvent():
              case BonsoirDiscoveryUnknownEvent():
                break;
            }
          },
          onError: (Object e, StackTrace st) {
            AppLoggers.cast.w('mDNS discovery stream error', error: e, stackTrace: st);
            emitDevices(isScanning: false, error: e);
          },
        );

        await d.start();
      } catch (e, st) {
        AppLoggers.cast.w('Failed to start mDNS Chromecast discovery', error: e, stackTrace: st);
        emitDevices(isScanning: false, error: e);
      }
    }

    Future<void> stop() async {
      cancelled = true;
      await sub?.cancel();
      sub = null;
      final d = discovery;
      discovery = null;
      if (d != null) {
        try {
          await d.stop();
        } catch (e, st) {
          AppLoggers.cast.d('Error stopping mDNS discovery', error: e, stackTrace: st);
        }
      }
      if (!controller.isClosed) {
        await controller.close();
      }
    }

    controller = StreamController<CastDiscoverySnapshot>(
      onListen: () => unawaited(start()),
      onCancel: stop,
    );

    return controller.stream;
  }

  ChromecastDevice? _serviceToDevice(BonsoirService service) {
    final host = selectPreferredHostAddress(service.hostAddresses, service.hostname);
    if (host == null || host.isEmpty) {
      return null;
    }
    final port = service.port > 0 ? service.port : defaultChromecastPort;
    final attrs = service.attributes;
    final rawFn = attrs['fn'];
    final rawMd = attrs['md'];
    final rawId = attrs['id'];
    final rawCa = attrs['ca'];

    final decodedName = rawFn != null && rawFn.isNotEmpty ? decodeDnsEscapes(rawFn).trim() : decodeDnsEscapes(service.name).trim();
    final decodedModel = rawMd != null && rawMd.isNotEmpty ? decodeDnsEscapes(rawMd).trim() : '';
    final id = (rawId != null && rawId.trim().isNotEmpty) ? rawId.trim() : formatEndpointKey(host, port);
    final capabilities = rawCa != null ? int.tryParse(rawCa.trim()) : null;

    return ChromecastDevice(
      id: id,
      name: decodedName.isNotEmpty ? decodedName : formatEndpointLabel(host, port),
      model: decodedModel,
      host: host,
      port: port,
      capabilities: capabilities,
      isManual: false,
      isDiscovered: true,
    );
  }
}
