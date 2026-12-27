import 'package:flutter_test/flutter_test.dart';
import 'package:ilovlya/src/cast/cast_models.dart';
import 'package:ilovlya/src/cast/manual_devices_store.dart';
import 'package:ilovlya/src/model/download.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('Discovery helpers, MIME mapping & manual endpoint store (AC-3)', () {
    test('decodeDnsEscapes decodes Avahi RFC 1035 decimal UTF-8 escapes and keeps UTF-8 intact', () {
      const avahiEscaped = r'\208\147\208\190\209\129\209\130\208\184\208\189\208\176\209\143';
      expect(decodeDnsEscapes(avahiEscaped), 'Гостиная');
      expect(decodeDnsEscapes('Гостиная'), 'Гостиная');
      expect(decodeDnsEscapes(r'Living\ Room'), 'Living Room');
    });

    test('selectPreferredHostAddress prefers IPv4 over link-local IPv6, falls back cleanly', () {
      expect(
        selectPreferredHostAddress(['fe80::1234:abcd', '192.168.50.127'], 'chromecast.local.'),
        '192.168.50.127',
      );
      expect(
        selectPreferredHostAddress(['fe80::1234:abcd', 'fd00::42'], 'chromecast.local.'),
        'fd00::42',
      );
      expect(
        selectPreferredHostAddress(['fe80::1234:abcd'], 'chromecast.local.'),
        'chromecast.local',
      );
    });

    test('parseHostPort validates IPv4, host:port, IPv6, and rejects malformed inputs', () {
      expect(parseHostPort('192.168.50.127'), ('192.168.50.127', 8009));
      expect(parseHostPort('192.168.50.127:8010'), ('192.168.50.127', 8010));
      expect(parseHostPort('[fd00::1]:9000'), ('fd00::1', 9000));
      expect(parseHostPort('fd00::1', rawPort: '8009'), ('fd00::1', 8009));
      expect(parseHostPort('chromecast.local'), ('chromecast.local', 8009));

      expect(parseHostPort(''), isNull);
      expect(parseHostPort('http://192.168.50.127'), isNull);
      expect(parseHostPort('192.168.50.127', rawPort: '0'), isNull);
      expect(parseHostPort('192.168.50.127', rawPort: '70000'), isNull);
      expect(parseHostPort('bad host name'), isNull);
    });

    test('formatEndpointKey brackets IPv6 literals unambiguously', () {
      expect(formatEndpointKey('192.168.50.127', 8009), '192.168.50.127:8009');
      expect(formatEndpointKey('fd00::1', 8009), '[fd00::1]:8009');
    });

    test('mimeTypeForDownload normalizes ext and handles audio-only mp4', () {
      expect(mimeTypeForDownload(Download(ext: '.MP4', hasVideo: true, hasAudio: true)), 'video/mp4');
      expect(mimeTypeForDownload(Download(ext: 'mp4', hasVideo: false, hasAudio: true)), 'audio/mp4');
      expect(mimeTypeForDownload(Download(ext: 'm4a', hasVideo: false, hasAudio: true)), 'audio/mp4');
      expect(mimeTypeForDownload(Download(ext: 'webm', hasVideo: false, hasAudio: true)), 'audio/webm');
      expect(mimeTypeForDownload(Download(ext: 'mp3', hasVideo: false, hasAudio: true)), 'audio/mpeg');
      expect(mimeTypeForDownload(Download(ext: 'mkv', hasVideo: true, hasAudio: true)), 'video/x-matroska');
    });

    test('ManualChromecastDevicesStore persists, deduplicates, and removes endpoints', () async {
      SharedPreferences.setMockInitialValues({});
      const store = ManualChromecastDevicesStore();

      expect(await store.load(), isEmpty);

      await store.add(const ManualChromecastEndpoint(host: '192.168.50.127', port: 8009, name: 'Гостиная'));
      await store.add(const ManualChromecastEndpoint(host: 'fd00::1', port: 8009, name: 'IPv6 TV'));
      // Updating same host:port replaces instead of duplicating.
      await store.add(const ManualChromecastEndpoint(host: '192.168.50.127', port: 8009, name: 'Living Room'));

      final loaded = await store.load();
      expect(loaded.length, 2);
      expect(loaded.map((e) => e.endpointKey), containsAll(['192.168.50.127:8009', '[fd00::1]:8009']));
      expect(loaded.firstWhere((e) => e.host == '192.168.50.127').name, 'Living Room');

      await store.remove('fd00::1', 8009);
      final afterRemove = await store.load();
      expect(afterRemove.length, 1);
      expect(afterRemove.single.host, '192.168.50.127');
    });
  });
}
