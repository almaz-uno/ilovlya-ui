import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../settings/settings_provider.dart';

part 'directories_riverpod.g.dart';

class StorePlaces {
  final String dataDir;
  final String mediaDir;

  Directory recordings() {
    return Directory(p.join(dataDir, "recordings"));
  }

  Directory downloads() {
    return Directory(p.join(dataDir, "downloads"));
  }

  Directory thumbnails() {
    return Directory(p.join(dataDir, "thumbnails"));
  }

  Directory media() {
    return Directory(mediaDir);
  }

  Directory data() {
    return Directory(dataDir);
  }

  File tagsFile() {
    return File(p.join(dataDir, "tags.json"));
  }

  File progressJournalFile() {
    return File(p.join(dataDir, "progress_journal.json"));
  }

  StorePlaces({
    required this.dataDir,
    required this.mediaDir,
  }) {
    if (dataDir.isNotEmpty) {
      recordings().createSync(recursive: true);
      downloads().createSync(recursive: true);
      thumbnails().createSync(recursive: true);
    }
  }
}

@Riverpod(keepAlive: true)
Future<StorePlaces> storePlaces(Ref ref) async {
  // selectAsync waits for settings to load instead of throwing on AsyncLoading;
  // both dependencies are registered before the first await.
  final dataDir = ref.watch(settingsProvider.selectAsync((value) => value.dataStorageDirectory));
  final mediaDir = ref.watch(settingsProvider.selectAsync((value) => value.mediaStorageDirectory));

  return StorePlaces(dataDir: await dataDir, mediaDir: await mediaDir);
}
