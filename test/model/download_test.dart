import 'package:flutter_test/flutter_test.dart';
import 'package:ilovlya/src/model/download.dart';

void main() {
  group('Download JSON serialization and playability', () {
    test('parses playable, available_bytes, and expected_size when present', () {
      final d = Download.fromJson({
        'id': 'dl-1',
        'title': 'Sample',
        'recording_id': 'rec-1',
        'format_id': '18',
        'url': 'https://example.invalid/api/recordings/downloads/dl-1/content/sample.mp4',
        'filename': 'sample.mp4',
        'ext': 'mp4',
        'resolution': '640x360',
        'has_video': true,
        'has_audio': true,
        'size': 0,
        'status': 'in_progress',
        'progress': '[download]  12.5% of  150.00MiB at    1.50MiB/s ETA 01:28',
        'playable': true,
        'available_bytes': 19660800,
        'expected_size': 157286400,
      });

      expect(d.status, 'in_progress');
      expect(d.playable, isTrue);
      expect(d.availableBytes, 19660800);
      expect(d.expectedSize, 157286400);
      expect(d.isPlayable, isTrue);

      final roundTrip = Download.fromJson(d.toJson());
      expect(roundTrip.playable, isTrue);
      expect(roundTrip.availableBytes, 19660800);
      expect(roundTrip.expectedSize, 157286400);
    });

    test('defaults safely when new fields are absent (older server)', () {
      final inProgress = Download.fromJson({
        'id': 'dl-2',
        'status': 'in_progress',
        'progress': '[download]  25.0% of  100.00MiB',
      });
      expect(inProgress.playable, isFalse);
      expect(inProgress.availableBytes, isNull);
      expect(inProgress.expectedSize, isNull);
      expect(inProgress.isPlayable, isFalse);

      final ready = Download.fromJson({
        'id': 'dl-3',
        'status': 'ready',
        'size': 1024,
      });
      expect(ready.playable, isFalse);
      expect(ready.availableBytes, isNull);
      expect(ready.expectedSize, isNull);
      expect(ready.isPlayable, isTrue);
    });

    test('isPlayable reflects status == ready || playable', () {
      expect(Download(status: 'ready', playable: false).isPlayable, isTrue);
      expect(Download(status: 'ready', playable: true).isPlayable, isTrue);
      expect(Download(status: 'in_progress', playable: true).isPlayable, isTrue);
      expect(Download(status: 'in_progress', playable: false).isPlayable, isFalse);
      expect(Download(status: 'new', playable: false).isPlayable, isFalse);
      expect(Download(status: 'stale', playable: false).isPlayable, isFalse);
    });

    test('progressByLastLine parses stripped yt-dlp progress lines into [0.0, 1.0]', () {
      final d = Download(
        status: 'in_progress',
        progress: '[youtube] abc: Downloading webpage\n'
            '[download] Destination: /tmp/.staging/sample.mp4\n'
            '[download]  42.7% of  200.00MiB at    2.10MiB/s ETA 00:54',
      );
      final value = d.progressByLastLine();
      expect(value, isNotNull);
      expect(value!, closeTo(0.427, 1e-6));
      expect(value, inInclusiveRange(0.0, 1.0));

      expect(Download(progress: '').progressByLastLine(), isNull);
      expect(Download(progress: '[download] 100% of 200.00MiB').progressByLastLine(), closeTo(1.0, 1e-6));
    });
  });
}
