import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'cast_models.dart';

/// `SharedPreferences` key storing user-entered Chromecast endpoints.
const String manualChromecastDevicesPrefsKey = 'chromecast_manual_devices_v1';

/// Persists manually entered Chromecast `host[:port]` endpoints in `SharedPreferences`.
class ManualChromecastDevicesStore {
  const ManualChromecastDevicesStore();

  Future<List<ManualChromecastEndpoint>> load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(manualChromecastDevicesPrefsKey);
    if (raw == null || raw.isEmpty) {
      return const [];
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) {
        return const [];
      }
      final seen = <String>{};
      final result = <ManualChromecastEndpoint>[];
      for (final item in decoded) {
        if (item is Map<String, dynamic>) {
          final endpoint = ManualChromecastEndpoint.fromJson(item);
          if (endpoint.host.isNotEmpty &&
              endpoint.port >= 1 &&
              endpoint.port <= 65535 &&
              seen.add(endpoint.endpointKey)) {
            result.add(endpoint);
          }
        }
      }
      return result;
    } catch (_) {
      return const [];
    }
  }

  Future<List<ManualChromecastEndpoint>> add(ManualChromecastEndpoint endpoint) async {
    final current = await load();
    final updated = <ManualChromecastEndpoint>[
      for (final existing in current)
        if (existing.endpointKey != endpoint.endpointKey) existing,
      endpoint,
    ];
    await _save(updated);
    return updated;
  }

  Future<List<ManualChromecastEndpoint>> remove(String host, int port) async {
    final targetKey = formatEndpointKey(host, port);
    final current = await load();
    final updated = current.where((e) => e.endpointKey != targetKey).toList();
    await _save(updated);
    return updated;
  }

  Future<void> _save(List<ManualChromecastEndpoint> endpoints) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      manualChromecastDevicesPrefsKey,
      jsonEncode(endpoints.map((e) => e.toJson()).toList()),
    );
  }
}
